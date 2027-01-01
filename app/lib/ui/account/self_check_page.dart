import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../diagnostics/app_error_log.dart';
import '../../state/connection_state.dart';
import '../../state/features_state.dart';
import '../../state/memory_goals.dart';
import '../../state/plugins_state.dart' show installedPluginsProvider;
import '../../state/self_check.dart';
import '../../state/sessions_state.dart' show currentSessionProvider;
import '../../state/usage_state.dart';
import '../common/app_dialog.dart';
import '../common/brief_notice.dart';
import '../common/list_page_row.dart';
import '../features/schedules_page.dart';
import '../plugins/backup_page.dart';
import '../settings/diagnostics_page.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import 'duplicate_schedules.dart';

enum _Group { memory, tools, plugins, proactive, usage, history }

extension on _Group {
  String get title => switch (this) {
    _Group.memory => '记忆',
    _Group.tools => '工具与浏览器',
    _Group.plugins => '插件',
    _Group.proactive => '主动消息',
    _Group.usage => '消耗',
    _Group.history => '历史与日志',
  };
}

Color _statusColor(CheckStatus status) => switch (status) {
  CheckStatus.ok => const Color(0xFF2E9E5B),
  CheckStatus.warn => const Color(0xFFE0A100),
  CheckStatus.fail => const Color(0xFFD64545),
  CheckStatus.unknown => const Color(0xFF9A9A9A),
};

String _statusWord(CheckStatus status) => switch (status) {
  CheckStatus.ok => '正常',
  CheckStatus.warn => '注意',
  CheckStatus.fail => '异常',
  CheckStatus.unknown => '未测',
};

/// 功能自检中心:六组红黄绿直接摆,每组立即测试,详情进二级页。
/// 数据全走现有 provider;测不到的明说,不编造。
class SelfCheckPage extends ConsumerStatefulWidget {
  const SelfCheckPage({super.key});

  @override
  ConsumerState<SelfCheckPage> createState() => _SelfCheckPageState();
}

class _SelfCheckPageState extends ConsumerState<SelfCheckPage> {
  final _results = <_Group, CheckResult>{};
  final _running = <_Group>{};
  DateTime? _lastAll;

  @override
  void initState() {
    super.initState();
    unawaited(ensureDailyMemoryBackup().catchError((Object _) => false));
  }

  Future<void> _run(_Group group) async {
    if (_running.contains(group)) return;
    setState(() => _running.add(group));
    final watch = Stopwatch()..start();
    CheckResult result;
    try {
      result = await _check(group).timeout(const Duration(seconds: 35));
    } on TimeoutException {
      result = const CheckResult(status: CheckStatus.fail, summary: '测试超时', lines: ['35 秒没回来,多半是引擎没连上或卡住了。']);
    } on Object catch (error) {
      result = CheckResult(status: CheckStatus.fail, summary: '测试失败', lines: ['$error']);
    }
    watch.stop();
    if (!mounted) return;
    setState(() {
      _running.remove(group);
      _results[group] = result.stamped(watch.elapsedMilliseconds);
    });
  }

  Future<void> _runAll() async {
    for (final group in _Group.values) {
      await _run(group);
    }
    if (mounted) setState(() => _lastAll = DateTime.now());
  }

  Future<CheckResult> _check(_Group group) => switch (group) {
    _Group.memory => _checkMemory(),
    _Group.tools => _checkTools(),
    _Group.plugins => _checkPlugins(),
    _Group.proactive => _checkProactive(),
    _Group.usage => _checkUsage(),
    _Group.history => _checkHistory(),
  };

  Future<CheckResult> _checkMemory() async {
    final store = MemoryGoalsStore();
    final memory = await store.loadMemory();
    final goals = await store.loadGoals();
    final watch = Stopwatch()..start();
    final probe = memory.isEmpty ? '的' : memory.first.text.trim().split('').take(2).join();
    final hits = memory.where((e) => e.text.contains(probe)).length;
    watch.stop();
    final bundles = await ref.read(installedPluginsProvider.future).catchError((Object _) => null);
    final plugin = bundles?.where((b) => b.name == 'satoru-memory').firstOrNull;
    final backups = await listMemoryBackups();
    final lines = [
      '壳内长期记忆 ${memory.length} 条,目标 ${goals.length} 个',
      '词面检索「$probe」命中 $hits 条,耗时 ${watch.elapsedMilliseconds} 毫秒',
      '跨窗口记忆插件:${plugin == null
          ? '没查到(引擎未连或未装)'
          : plugin.enabled
          ? '已装已开'
          : '已装未开'}',
      '向量语义检索:壳里没有向量模型状态接口,现在按词面检索算',
      '记忆备份 ${backups.length} 份${backups.isEmpty ? '' : ',最近 ${backups.first.path.split('/').last}'};自动备份一天一次',
    ];
    final status = plugin != null && plugin.enabled
        ? CheckStatus.ok
        : memory.isEmpty
        ? CheckStatus.warn
        : CheckStatus.warn;
    return CheckResult(status: status, summary: '记住 ${memory.length} 条 · 备份 ${backups.length} 份', lines: lines);
  }

  Future<CheckResult> _checkTools() async {
    final conn = ref.read(activeConnectionProvider).value;
    final bundles = await ref.read(installedPluginsProvider.future).catchError((Object _) => null);
    final enabled = bundles?.where((b) => b.installed && b.enabled).length ?? 0;
    final lines = [
      '引擎:${conn == null
          ? '没连上'
          : conn.hasDsh
          ? '已连上'
          : '连的是无 DSH 主机'}',
      '已开插件 $enabled 个(工具多由插件和引擎提供)',
      '内置浏览器打开/读取/点击:要 AI 调用并经你授权才能真测,这里只查引擎和插件在不在,不冒充测过',
    ];
    return CheckResult(
      status: conn != null && conn.hasDsh ? CheckStatus.warn : CheckStatus.fail,
      summary: conn == null ? '引擎没连上' : '引擎已连 · 浏览器需授权实测',
      lines: lines,
    );
  }

  Future<CheckResult> _checkPlugins() async {
    await ref.read(installedPluginsProvider.notifier).refresh().catchError((Object _) {});
    final bundles = await ref.read(installedPluginsProvider.future);
    if (bundles == null) {
      return const CheckResult(status: CheckStatus.fail, summary: '查不到插件', lines: ['引擎没连上或插件列表没回来。']);
    }
    final installed = bundles.where((b) => b.installed).toList();
    final failed = installed.where((b) => b.error != null).toList();
    final lines = [
      '已装 ${installed.length} 个,已开 ${installed.where((b) => b.enabled).length} 个',
      if (failed.isEmpty) '没有加载失败的' else '加载失败:${failed.map((b) => b.title()).join('、')}',
      for (final b in installed)
        '${b.title()} ${b.version ?? ''} · ${b.enabled ? '开' : '关'}${b.error == null ? '' : ' · 有错误'}',
    ];
    return CheckResult(
      status: failed.isEmpty ? CheckStatus.ok : CheckStatus.fail,
      summary: '已装 ${installed.length} · 失败 ${failed.length}',
      lines: lines,
    );
  }

  Future<CheckResult> _checkProactive() async {
    ref.invalidate(schedulesProvider);
    final tasks = await ref.read(schedulesProvider.future);
    if (tasks == null) {
      return const CheckResult(status: CheckStatus.fail, summary: '查不到定时任务', lines: ['引擎没连上。']);
    }
    final duplicates = duplicateSchedules(tasks);
    final delivered = tasks.map((t) => t.lastDeliveredAt).whereType<DateTime>().toList()..sort();
    final lines = [
      '定时任务 ${tasks.length} 个,开着的 ${tasks.where((t) => t.active).length} 个',
      if (duplicates.isEmpty)
        '没发现同目标、同规则、同内容的重复任务'
      else
        for (final group in duplicates) '重复 ${group.length} 个:${group.first.title}（可选择保留哪一条）',
      delivered.isEmpty ? '还没有送达记录' : '最近送达 ${delivered.last.toLocal()}',
    ];
    return CheckResult(
      status: duplicates.isEmpty ? CheckStatus.ok : CheckStatus.warn,
      summary: '${tasks.length} 个任务${duplicates.isEmpty ? '' : ' · 有重复'}',
      lines: lines,
    );
  }

  Future<CheckResult> _checkUsage() async {
    final sessionId = ref.read(currentSessionProvider);
    if (sessionId == null) {
      return const CheckResult(
        status: CheckStatus.warn,
        summary: '先打开一个对话',
        lines: ['token 按对话统计,当前没有打开的对话;今日/本月汇总没有现成接口,不编造。'],
      );
    }
    var usage = ref.read(sessionUsageProvider(sessionId));
    if (!usage.hasTokens) {
      await Future<void>.delayed(const Duration(milliseconds: 800));
      usage = ref.read(sessionUsageProvider(sessionId));
    }
    final total = usage.input + usage.output;
    return CheckResult(
      status: usage.hasTokens ? CheckStatus.ok : CheckStatus.warn,
      summary: '当前对话 ${formatTokens(total)} token',
      lines: [
        '输入 ${formatTokens(usage.input)}(缓存读 ${formatTokens(usage.cacheRead)}),输出 ${formatTokens(usage.output)}',
        '只显示 token,不算金额;今日/本月汇总没有现成接口,这里是当前对话的量。',
      ],
    );
  }

  Future<CheckResult> _checkHistory() async {
    final conn = ref.read(activeConnectionProvider).value;
    final errors = appErrorLog.snapshot();
    final lines = <String>[
      '错误日志 ${errors.length} 条${errors.isEmpty ? '' : ',最近一条:${errors.last.message.split('\n').first}'}',
      if (errors.isNotEmpty) errors.last.locallyCaptured ? '最近错误仅有本地捕获位置，缺少原始堆栈' : '最近错误带原始堆栈',
    ];
    if (conn == null || !conn.hasDsh) {
      return CheckResult(status: CheckStatus.fail, summary: '引擎没连上,检索测不了', lines: lines);
    }
    final watch = Stopwatch()..start();
    try {
      final page = await conn.client.searchSessionsPage('的').timeout(const Duration(seconds: 30));
      watch.stop();
      final ms = watch.elapsedMilliseconds;
      lines.insert(0, '历史检索「的」命中 ${page.items.length} 个对话,耗时 $ms 毫秒');
      return CheckResult(
        status: ms > 5000 ? CheckStatus.warn : CheckStatus.ok,
        summary: '检索 ${ms}ms · 错误 ${errors.length} 条',
        lines: lines,
      );
    } on Object catch (error) {
      watch.stop();
      lines.insert(0, '历史检索失败(${watch.elapsedMilliseconds} 毫秒):$error');
      return CheckResult(status: CheckStatus.fail, summary: '历史检索失败 · 错误 ${errors.length} 条', lines: lines);
    }
  }

  @override
  Widget build(BuildContext context) {
    final counts = {for (final s in CheckStatus.values) s: _results.values.where((r) => r.status == s).length};
    final untested = _Group.values.length - _results.length;
    return AppPage(
      title: '自检中心',
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ListPageCard(
                  margin: EdgeInsets.zero,
                  children: [
                    ListPageRow(
                      icon: AppIcons.done,
                      title:
                          '正常 ${counts[CheckStatus.ok]} · 注意 ${counts[CheckStatus.warn]} · 异常 ${counts[CheckStatus.fail]} · 未测 $untested',
                      subtitle: _lastAll == null ? '点全部检测,或逐组立即测试' : '上次全检 $_lastAll',
                      trailing: FilledButton(
                        onPressed: _running.isEmpty ? () => unawaited(_runAll()) : null,
                        child: const Text('全部检测'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                ListPageCard(
                  margin: EdgeInsets.zero,
                  children: [
                    for (final group in _Group.values)
                      ListPageRow(
                        key: ValueKey('self-check-${group.name}'),
                        leading: Container(
                          width: 12,
                          height: 12,
                          decoration: BoxDecoration(
                            color: _statusColor(_results[group]?.status ?? CheckStatus.unknown),
                            shape: BoxShape.circle,
                          ),
                        ),
                        title: group.title,
                        subtitle: _running.contains(group) ? '检测中…' : _results[group]?.summary ?? '未测,点立即测试',
                        trailing: TextButton(
                          onPressed: _running.contains(group) ? null : () => unawaited(_run(group)),
                          child: const Text('立即测试'),
                        ),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => _GroupDetailPage(
                              group: group,
                              result: _results[group],
                              onTest: () async {
                                await _run(group);
                                return _results[group];
                              },
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                ListPageCard(
                  margin: EdgeInsets.zero,
                  children: [
                    ListPageRow(
                      icon: AppIcons.save,
                      title: '记忆备份',
                      subtitle: '导出/导入,自动备份一天一次',
                      chevron: true,
                      onTap: () =>
                          Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const MemoryBackupPage())),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _GroupDetailPage extends StatefulWidget {
  const _GroupDetailPage({required this.group, required this.result, required this.onTest});

  final _Group group;
  final CheckResult? result;
  final Future<CheckResult?> Function() onTest;

  @override
  State<_GroupDetailPage> createState() => _GroupDetailPageState();
}

class _GroupDetailPageState extends State<_GroupDetailPage> {
  late CheckResult? _result = widget.result;
  var _running = false;

  Future<void> _test() async {
    setState(() => _running = true);
    final result = await widget.onTest();
    if (!mounted) return;
    setState(() {
      _running = false;
      _result = result;
    });
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final latestError = widget.group == _Group.history ? appErrorLog.snapshot().lastOrNull : null;
    return AppPage(
      title: widget.group.title,
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ListPageCard(
                  margin: EdgeInsets.zero,
                  children: [
                    ListPageRow(
                      leading: Container(
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(
                          color: _statusColor(result?.status ?? CheckStatus.unknown),
                          shape: BoxShape.circle,
                        ),
                      ),
                      title: result == null ? '未测' : '${_statusWord(result.status)} · ${result.summary}',
                      subtitle: result?.elapsedMs == null ? null : '耗时 ${result!.elapsedMs} 毫秒',
                      trailing: FilledButton(
                        onPressed: _running ? null : () => unawaited(_test()),
                        child: Text(_running ? '检测中' : '立即测试'),
                      ),
                    ),
                    if (result != null)
                      for (final line in result.lines) ListPageRow(title: line, titleMaxLines: 3),
                  ],
                ),
                const SizedBox(height: 16),
                if (widget.group == _Group.memory)
                  FilledButton(
                    onPressed: () =>
                        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const MemoryBackupPage())),
                    child: const Text('记忆备份'),
                  ),
                if (widget.group == _Group.proactive) DuplicateScheduleGroups(onRefresh: _test),
                if (widget.group == _Group.proactive)
                  FilledButton(
                    onPressed: () =>
                        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SchedulesPage())),
                    child: const Text('去看定时任务'),
                  ),
                if (latestError != null)
                  ExpansionTile(
                    title: const Text('最近一次错误的堆栈'),
                    children: [Padding(padding: const EdgeInsets.all(16), child: SelectableText(latestError.stack))],
                  ),
                if (widget.group == _Group.history || widget.group == _Group.tools)
                  FilledButton(
                    onPressed: () =>
                        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const DiagnosticsPage())),
                    child: const Text('引擎诊断'),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// 记忆备份二级页:壳内记忆+目标导出/导入(合并不覆盖二选一),
/// 自动备份一天一次,历史可分享。跨窗口记忆插件数据走一键备份。
class MemoryBackupPage extends StatefulWidget {
  const MemoryBackupPage({super.key});

  @override
  State<MemoryBackupPage> createState() => _MemoryBackupPageState();
}

class _MemoryBackupPageState extends State<MemoryBackupPage> {
  var _working = false;
  var _reload = 0;

  Future<void> _export() async {
    if (_working) return;
    setState(() => _working = true);
    try {
      await ensureDailyMemoryBackup();
      final store = MemoryGoalsStore();
      final memory = await store.loadMemory();
      final goals = await store.loadGoals();
      final now = DateTime.now();
      String two(int n) => n.toString().padLeft(2, '0');
      final name = 'satoru-memory-${now.year}${two(now.month)}${two(now.day)}-${two(now.hour)}${two(now.minute)}.json';
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/$name');
      await file.writeAsString('${jsonEncode(memoryBackupJson(memory, goals, now: now))}\n', flush: true);
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'application/json', name: name)],
          subject: name,
        ),
      );
      if (mounted) setState(() => _reload++);
    } on Object catch (error) {
      if (mounted) showBriefNotice(context, '导出失败:$error');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _import() async {
    if (_working) return;
    setState(() => _working = true);
    try {
      final picked = (await FilePicker.pickFiles()).firstOrNull;
      final path = picked?.path;
      if (path == null) return;
      final parsed = parseMemoryBackup(await File(path).readAsString());
      if (!mounted) return;
      final overwrite = await showAppDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('导入记忆备份'),
          content: Text('包里记忆 ${parsed.memory.length} 条、目标 ${parsed.goals.length} 个。合并是只加没有的,覆盖是换成包里的。'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('取消')),
            TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('合并')),
            FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('覆盖')),
          ],
        ),
      );
      if (overwrite == null) return;
      final store = MemoryGoalsStore();
      await store.saveMemory(mergeMemory(await store.loadMemory(), parsed.memory, overwrite: overwrite));
      await store.saveGoals(mergeGoals(await store.loadGoals(), parsed.goals, overwrite: overwrite));
      if (mounted) {
        showBriefNotice(context, '导入好了');
        setState(() => _reload++);
      }
    } on Object catch (error) {
      if (mounted) showBriefNotice(context, '导入失败:$error');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppPage(
      title: '记忆备份',
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('导出包只含壳内记忆和目标,不含密钥。换手机、换模型导入就能接着认识你。跨窗口记忆插件的数据在「一键备份」里。自动备份一天一次。'),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton(
                        onPressed: _working ? null : () => unawaited(_export()),
                        child: const Text('导出记忆包'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _working ? null : () => unawaited(_import()),
                        child: const Text('导入恢复'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: () =>
                      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const BackupPage())),
                  child: const Text('一键备份(含跨窗口记忆插件数据)'),
                ),
                const SizedBox(height: 16),
                FutureBuilder<List<File>>(
                  key: ValueKey(_reload),
                  future: listMemoryBackups(),
                  builder: (context, snapshot) {
                    final files = snapshot.data ?? const <File>[];
                    if (files.isEmpty) return const Text('还没有备份历史');
                    return ListPageCard(
                      margin: EdgeInsets.zero,
                      title: '备份历史 ${files.length} 份',
                      children: [
                        for (final file in files)
                          ListPageRow(
                            icon: AppIcons.save,
                            title: file.path.split('/').last,
                            subtitle: '${(file.lengthSync() / 1024).toStringAsFixed(1)} KB',
                            trailing: TextButton(
                              onPressed: () => unawaited(
                                SharePlus.instance.share(
                                  ShareParams(files: [XFile(file.path, mimeType: 'application/json')]),
                                ),
                              ),
                              child: const Text('分享'),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
