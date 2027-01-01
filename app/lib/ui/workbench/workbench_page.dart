import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/agent_live_state.dart';
import '../../state/work_accounts.dart';
import '../../state/workbench.dart';
import '../remote/agent_live_card.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import 'work_accounts_page.dart';
import 'work_services_page.dart';

/// 工作台信息架构(分层,不一页堆完):
/// 首页(总览+入口) -> 派活验收 / 账号额度 / 网关与ACP / 自动化与MFA(二级)
/// -> 任务详情·账号详情(三级) / 新建任务·登记账号(编辑页)。子页均有返回。
class WorkbenchPage extends ConsumerWidget {
  const WorkbenchPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final live = ref.watch(workbenchLiveProvider);
    final tasks = ref.watch(workbenchProvider).value ?? const <WorkTask>[];
    final accounts = ref.watch(workAccountsProvider).value ?? const <WorkAccount>[];
    final running = workbenchByStatus(tasks, WorkTaskStatus.running).length;
    final review = workbenchByStatus(tasks, WorkTaskStatus.review).length;
    final active = accounts.where((a) => a.isActive).length;
    final low = accounts.where((a) => a.weeklyRemainingPercent >= 0 && a.weeklyRemainingPercent < 10).length;
    final pool = accounts.where((a) => a.inApiPool).length;
    final auto = accounts.where((a) => a.autoWakeup || a.autoRefresh || a.mfaEnabled).length;
    void push(Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    return AppPage(
      title: '工作台',
      showLargeTitle: false,
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _SummaryStrip(running: running, review: review, accounts: accounts.length, low: low),
                const SizedBox(height: 10),
                _Entry(
                  icon: Icons.assignment_outlined,
                  title: '派活验收',
                  subtitle: '干活中 $running · 等验收 $review',
                  badge: review,
                  onTap: () => push(const WorkDispatchPage()),
                ),
                _Entry(
                  icon: Icons.account_circle_outlined,
                  title: '账号额度',
                  subtitle: '${accounts.length} 个账号 · 启用中 $active${low > 0 ? ' · 低额度 $low' : ''}',
                  badge: low,
                  onTap: () => push(const WorkAccountsPage()),
                ),
                _Entry(
                  icon: Icons.hub_outlined,
                  title: '网关与 ACP',
                  subtitle: 'API 池可用 $pool · 本地 Agent 登记',
                  onTap: () => push(const WorkServicesPage()),
                ),
                _Entry(
                  icon: Icons.schedule_outlined,
                  title: '自动化与 MFA',
                  subtitle: auto == 0 ? '自动唤醒 / 自动刷新 / MFA 开关' : '$auto 个账号已开自动化或 MFA',
                  onTap: () => push(const WorkAutomationPage()),
                ),
                if (live.hasError)
                  TextButton.icon(
                    onPressed: () => ref.invalidate(agentLiveProvider),
                    icon: const Icon(Icons.refresh),
                    label: const Text('实时会话同步失败，点击重试'),
                  )
                else if (live.value case final sessions? when sessions.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  AgentLiveCard(live: sessions, labelOf: (id) => id),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _SummaryStrip extends StatelessWidget {
  const _SummaryStrip({required this.running, required this.review, required this.accounts, required this.low});
  final int running, review, accounts, low;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget cell(String label, int value, {bool warn = false}) => Expanded(
      child: Column(
        children: [
          Text(
            '$value',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: warn && value > 0 ? scheme.error : null),
          ),
          Text(label, style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
        ],
      ),
    );
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [cell('干活中', running), cell('等验收', review), cell('账号', accounts), cell('低额度', low, warn: true)],
        ),
      ),
    );
  }
}

class _Entry extends StatelessWidget {
  const _Entry({required this.icon, required this.title, required this.subtitle, required this.onTap, this.badge = 0});
  final IconData icon;
  final String title, subtitle;
  final VoidCallback onTap;
  final int badge;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: Icon(icon),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(subtitle),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (badge > 0)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(color: scheme.primaryContainer, borderRadius: BorderRadius.circular(999)),
                child: Text('$badge', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
              ),
            const Icon(Icons.chevron_right),
          ],
        ),
        onTap: onTap,
      ),
    );
  }
}

/// 二级:派活验收。员工条 + 五状态列(默认等验收)+ 任务卡 -> 详情/新建。
class WorkDispatchPage extends ConsumerStatefulWidget {
  const WorkDispatchPage({super.key});
  @override
  ConsumerState<WorkDispatchPage> createState() => _WorkDispatchPageState();
}

class _WorkDispatchPageState extends ConsumerState<WorkDispatchPage> {
  WorkTaskStatus? _tab;
  @override
  Widget build(BuildContext context) {
    final tasksAsync = ref.watch(workbenchProvider);
    return AppPage(
      title: '派活验收',
      showLargeTitle: false,
      actions: [
        GlassIconButton(
          key: const ValueKey('workbench-dispatch'),
          icon: AppIcons.add,
          tooltip: '新建任务',
          onPressed: () async {
            final created = await Navigator.of(context)
                .push<bool>(MaterialPageRoute(builder: (_) => const WorkTaskCreatePage()));
            if (created == true && mounted) setState(() => _tab = WorkTaskStatus.queued);
          },
        ),
      ],
      slivers: [
        SliverToBoxAdapter(
          child: tasksAsync.when(
            loading: () => const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (e, _) => Padding(padding: const EdgeInsets.all(24), child: Text('任务板读不出来:$e')),
            data: (tasks) {
              final tab = _tab ?? workbenchDefaultTab(tasks);
              final list = workbenchByStatus(tasks, tab);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _EmployeeStrip(tasks: tasks),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
                    child: Row(
                      children: [
                        for (final s in WorkTaskStatus.values) ...[
                          ChoiceChip(
                            label: Text('${s.label} ${workbenchByStatus(tasks, s).length}'),
                            selected: tab == s,
                            onSelected: (_) => setState(() => _tab = s),
                          ),
                          const SizedBox(width: 6),
                        ],
                      ],
                    ),
                  ),
                  if (list.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(32),
                      child: Center(child: Text(tab == WorkTaskStatus.queued ? '还没有活,点右上新建任务' : '这一列空着')),
                    )
                  else
                    for (final task in list)
                      _TaskCard(
                        task: task,
                        repoBusy: workbenchRepoBusy(tasks, task.repo, exceptId: task.id),
                        depBlocked: workbenchDependencyBlocked(tasks, task),
                        onTap: () =>
                            Navigator.of(context)
                                .push(MaterialPageRoute<void>(builder: (_) => WorkTaskDetailPage(taskId: task.id))),
                      ),
                  const SizedBox(height: 24),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class _EmployeeStrip extends StatelessWidget {
  const _EmployeeStrip({required this.tasks});
  final List<WorkTask> tasks;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final running = tasks.where((t) => t.status == WorkTaskStatus.running).length;
    final review = tasks.where((t) => t.status == WorkTaskStatus.review).length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('员工', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(width: 8),
              Text('干活中 $running · 等验收 $review', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
            ],
          ),
          const SizedBox(height: 6),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final lane in WorkLane.values) ...[
                  Builder(
                    builder: (context) {
                      final run = tasks.where((t) => t.lane == lane && t.status == WorkTaskStatus.running).length;
                      final rev = tasks.where((t) => t.lane == lane && t.status == WorkTaskStatus.review).length;
                      return Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: rev > 0 ? scheme.primaryContainer : scheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.circle, size: 7, color: run > 0 ? Colors.green.shade600 : scheme.outline),
                            const SizedBox(width: 6),
                            Text(
                              '${lane.label} $run/$rev',
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                  const SizedBox(width: 6),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TaskCard extends StatelessWidget {
  const _TaskCard({required this.task, required this.repoBusy, required this.depBlocked, required this.onTap});
  final WorkTask task;
  final bool repoBusy;
  final bool depBlocked;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final meta = [
      task.lane.label,
      task.route.label,
      if (task.repo.isNotEmpty) task.repo,
      if (depBlocked && task.status == WorkTaskStatus.queued) '等前置',
      if (repoBusy && task.status == WorkTaskStatus.queued) '同仓排队',
      if (task.tokens > 0) '${task.tokens} token',
    ].join(' · ');
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 5),
                child: Icon(
                  Icons.circle,
                  size: 8,
                  color: task.status == WorkTaskStatus.failed
                      ? scheme.error
                      : task.status == WorkTaskStatus.review
                      ? scheme.primary
                      : task.status == WorkTaskStatus.running
                      ? Colors.green.shade600
                      : scheme.outline,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      task.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, height: 1.25),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                    ),
                    if (task.status == WorkTaskStatus.failed && task.failureReason.isNotEmpty)
                      Text(
                        task.failureReason,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: scheme.error),
                      ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(task.status.label, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
              ),
              const Icon(Icons.chevron_right, size: 18),
            ],
          ),
        ),
      ),
    );
  }
}

class WorkTaskCreatePage extends ConsumerStatefulWidget {
  const WorkTaskCreatePage({super.key});
  @override
  ConsumerState<WorkTaskCreatePage> createState() => _WorkTaskCreatePageState();
}

class _WorkTaskCreatePageState extends ConsumerState<WorkTaskCreatePage> {
  final _title = TextEditingController();
  final _detail = TextEditingController();
  final _repo = TextEditingController();
  final _checks = [TextEditingController(), TextEditingController(), TextEditingController()];
  WorkLane _lane = WorkLane.feature;
  DispatchRoute _route = DispatchRoute.api;
  String _dependsOnId = '';
  @override
  void dispose() {
    _title.dispose();
    _detail.dispose();
    _repo.dispose();
    for (final c in _checks) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tasks = ref.watch(workbenchProvider).value ?? const <WorkTask>[];
    final open = tasks.where((t) => t.status != WorkTaskStatus.done).toList();
    return AppPage(
      title: '新建任务',
      showLargeTitle: false,
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _title,
                  decoration: const InputDecoration(labelText: '标题'),
                  autofocus: true,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _detail,
                  decoration: const InputDecoration(labelText: '目标与约束'),
                  minLines: 3,
                  maxLines: 6,
                ),
                const SizedBox(height: 16),
                Text('验收清单', style: Theme.of(context).textTheme.titleSmall),
                for (var i = 0; i < _checks.length; i++)
                  TextField(
                    controller: _checks[i],
                    decoration: InputDecoration(labelText: '验收项 ${i + 1}'),
                  ),
                TextButton(
                  onPressed: () => setState(() => _checks.add(TextEditingController())),
                  child: const Text('加一项'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _repo,
                  decoration: const InputDecoration(labelText: '仓库(同仓库排队,粗活可空)'),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final lane in WorkLane.values)
                      ChoiceChip(
                        label: Text(lane.label),
                        selected: _lane == lane,
                        onSelected: (_) => setState(() => _lane = lane),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                SegmentedButton<DispatchRoute>(
                  segments: [for (final r in DispatchRoute.values) ButtonSegment(value: r, label: Text(r.label))],
                  selected: {_route},
                  onSelectionChanged: (v) => setState(() => _route = v.first),
                ),
                if (open.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  DropdownButtonFormField<String>(
                    initialValue: _dependsOnId,
                    decoration: const InputDecoration(labelText: '前置任务(可选)'),
                    items: [
                      const DropdownMenuItem(value: '', child: Text('无')),
                      for (final t in open)
                        DropdownMenuItem(
                          value: t.id,
                          child: Text(t.title, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (v) => setState(() => _dependsOnId = v ?? ''),
                  ),
                ],
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: () async {
                    if (_title.text.trim().isEmpty) return;
                    await ref
                        .read(workbenchProvider.notifier)
                        .dispatch(
                          title: _title.text,
                          detail: _detail.text,
                          lane: _lane,
                          route: _route,
                          repo: _repo.text,
                          checklist: [for (final c in _checks) c.text],
                          dependsOnId: _dependsOnId,
                        );
                    if (context.mounted) Navigator.of(context).pop(true);
                  },
                  child: const Text('建卡进待派'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class WorkTaskDetailPage extends ConsumerStatefulWidget {
  const WorkTaskDetailPage({super.key, required this.taskId});
  final String taskId;
  @override
  ConsumerState<WorkTaskDetailPage> createState() => _WorkTaskDetailPageState();
}

class _WorkTaskDetailPageState extends ConsumerState<WorkTaskDetailPage> {
  final _note = TextEditingController();
  int _tab = 0;
  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tasks = ref.watch(workbenchProvider).value ?? const <WorkTask>[];
    final task = tasks.where((t) => t.id == widget.taskId).firstOrNull;
    if (task == null) {
      return const AppPage(
        title: '工作台',
        slivers: [SliverToBoxAdapter(child: Center(child: Text('任务不在了')))],
      );
    }
    return AppPage(
      title: task.title,
      showLargeTitle: false,
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '${task.lane.label} · ${task.route.label}${task.repo.isEmpty ? '' : ' · ${task.repo}'} · ${task.status.label}${task.tokens > 0 ? ' · ${task.tokens} token' : ' · token 未统计'}',
                ),
                const SizedBox(height: 16),
                SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(value: 0, label: Text('说明')),
                    ButtonSegment(value: 1, label: Text('进度')),
                    ButtonSegment(value: 2, label: Text('验收')),
                  ],
                  selected: {_tab},
                  onSelectionChanged: (v) => setState(() => _tab = v.first),
                ),
                const SizedBox(height: 16),
                if (_tab == 0) ...[
                  if (task.detail.isNotEmpty) SelectableText(task.detail) else const Text('没有说明'),
                  if (task.checklist.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Text('验收清单', style: Theme.of(context).textTheme.titleSmall),
                    for (final c in task.checklist) Text('${c.checked ? '已勾' : '未勾'} · ${c.text}'),
                  ],
                ] else if (_tab == 1) ...[
                  if (task.timeline.isEmpty)
                    const Text('还没有进度记录')
                  else
                    for (final e in task.timeline.reversed)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(e.text),
                        subtitle: Text(
                          '${e.at.month}/${e.at.day} ${e.at.hour.toString().padLeft(2, '0')}:${e.at.minute.toString().padLeft(2, '0')}',
                        ),
                      ),
                ] else ...[
                  if (task.checklist.isEmpty)
                    const Text('没有验收清单')
                  else
                    for (var i = 0; i < task.checklist.length; i++)
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(task.checklist[i].text),
                        value: task.checklist[i].checked,
                        onChanged: (v) => ref.read(workbenchProvider.notifier).toggleCheck(task.id, i, v ?? false),
                      ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _note,
                    decoration: const InputDecoration(labelText: '主管评语 / 打回或失败理由'),
                    minLines: 2,
                    maxLines: 5,
                  ),
                ],
                const SizedBox(height: 24),
                for (final (label, status, needsNote) in _transitions(task.status)) ...[
                  FilledButton(onPressed: () => _move(task, status, needsNote), child: Text(label)),
                  const SizedBox(height: 10),
                ],
                TextButton(
                  onPressed: () async {
                    await ref.read(workbenchProvider.notifier).remove(task.id);
                    if (context.mounted) Navigator.of(context).pop();
                  },
                  child: const Text('删除任务'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  List<(String, WorkTaskStatus, bool)> _transitions(WorkTaskStatus status) => switch (status) {
    WorkTaskStatus.queued => [('开始干活', WorkTaskStatus.running, false), ('标失败', WorkTaskStatus.failed, true)],
    WorkTaskStatus.running => [
      ('交验收', WorkTaskStatus.review, false),
      ('退回待派', WorkTaskStatus.queued, false),
      ('标失败', WorkTaskStatus.failed, true),
    ],
    WorkTaskStatus.review => [
      ('验收通过', WorkTaskStatus.done, false),
      ('打回重做', WorkTaskStatus.running, true),
      ('标失败', WorkTaskStatus.failed, true),
    ],
    WorkTaskStatus.done => [('重新打开', WorkTaskStatus.queued, false)],
    WorkTaskStatus.failed => [('重开回待派', WorkTaskStatus.queued, false)],
  };

  Future<void> _move(WorkTask task, WorkTaskStatus status, bool needsNote) async {
    if (needsNote && _note.text.trim().isEmpty) {
      setState(() => _tab = 2);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('打回/失败必须写理由')));
      return;
    }
    final ok = await ref.read(workbenchProvider.notifier).move(task.id, status, reviewNote: _note.text.trim());
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('同仓库在干或前置未完成,先排队')));
    }
  }
}
