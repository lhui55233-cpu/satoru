// 功能自检中心:纯判定与记忆备份包格式。数据采集在 UI 层走现有
// provider,这里只放可测的聚合/去重/合并逻辑,不碰密钥。
import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart' show ScheduleTask;
import 'package:path_provider/path_provider.dart';

import 'memory_goals.dart';

enum CheckStatus { unknown, ok, warn, fail }

class CheckResult {
  const CheckResult({required this.status, required this.summary, this.lines = const [], this.elapsedMs, this.at});

  final CheckStatus status;
  final String summary;
  final List<String> lines;
  final int? elapsedMs;
  final DateTime? at;

  CheckResult stamped(int elapsedMs) =>
      CheckResult(status: status, summary: summary, lines: lines, elapsedMs: elapsedMs, at: DateTime.now());
}

/// 仅对齐同一投递目标、运行规则与正文。不同间隔的下一次运行可能碰巧相同。
String? _duplicateKey(ScheduleTask task) {
  if (!task.active || task.prompt.trim().isEmpty) return null;
  final when = task.scheduledAt?.toUtc().toIso8601String();
  final timing = switch (task.kind) {
    'daily' => task.time,
    'weekly' when task.time != null && task.weekdays.isNotEmpty => [task.time, task.weekdays.toSet().toList()..sort()],
    'cron' => task.expression,
    'rrule' => task.record['rrule'],
    'every' when task.everySeconds != null && when != null => [task.everySeconds, when],
    'at' || 'after' => when,
    _ => null,
  };
  if (timing == null || (task.sessionId == null && task.target == null)) return null;
  return jsonEncode([task.sessionId, task.target, task.kind, timing, task.timeZone, task.prompt.trim()]);
}

List<List<ScheduleTask>> duplicateSchedules(List<ScheduleTask> tasks) {
  final groups = <String, Map<String, ScheduleTask>>{};
  for (final task in tasks) {
    if (_duplicateKey(task) case final key?) (groups[key] ??= {})[task.id] = task;
  }
  return [
    for (final group in groups.values)
      if (group.length > 1) group.values.toList(),
  ];
}

/// 每次删除前重新核对保留项和待删项。并发编辑、主机变化或部分失败后立即停止。
Future<int> keepSchedule({
  required List<ScheduleTask> reviewed,
  required String keepId,
  required Future<List<ScheduleTask>> Function() catalog,
  required Future<bool> Function(ScheduleTask) delete,
}) async {
  final group = duplicateSchedules(reviewed).single;
  if (group.length != reviewed.length) throw StateError('任务列表已变化');
  final keep = group.singleWhere((t) => t.id == keepId);
  var deleted = 0;
  for (final task in group.where((t) => t.id != keepId)) {
    final current = await catalog();
    ScheduleTask unchanged(ScheduleTask before) => current.singleWhere(
      (t) =>
          t.id == before.id &&
          t.title == before.title &&
          t.updatedAt == before.updatedAt &&
          _duplicateKey(t) == _duplicateKey(before),
    );
    unchanged(keep);
    if (!await delete(unchanged(task))) throw StateError('任务已不存在');
    deleted++;
  }
  return deleted;
}

String formatTokens(int value) {
  if (value >= 1000000) return '${(value / 1000000).toStringAsFixed(2)}M';
  if (value >= 1000) return '${(value / 1000).toStringAsFixed(1)}k';
  return '$value';
}

// ── 记忆备份包 ────────────────────────────────────────────────────────────────

const memoryBackupFormat = 1;

Map<String, Object?> memoryBackupJson(List<MemoryEntry> memory, List<GoalEntry> goals, {DateTime? now}) => {
  'format': memoryBackupFormat,
  'app': 'Satoru',
  'kind': 'memory-backup',
  'createdAt': (now ?? DateTime.now()).toIso8601String(),
  'memory': [for (final e in memory) e.toJson()],
  'goals': [for (final e in goals) e.toJson()],
  'containsSecrets': false,
};

({List<MemoryEntry> memory, List<GoalEntry> goals}) parseMemoryBackup(String text) {
  final decoded = jsonDecode(text);
  if (decoded is! Map || decoded['format'] != memoryBackupFormat || decoded['kind'] != 'memory-backup') {
    throw const FormatException('不是记忆备份包');
  }
  List<T> entries<T>(String key, T? Function(Object?) fromJson) => [
    for (final raw in (decoded[key] as List? ?? const [])) ?fromJson(raw),
  ];
  return (memory: entries('memory', MemoryEntry.fromJson), goals: entries('goals', GoalEntry.fromJson));
}

/// 合并:同 id 或同文不重复进;覆盖:直接用导入的。
List<MemoryEntry> mergeMemory(List<MemoryEntry> current, List<MemoryEntry> imported, {required bool overwrite}) {
  if (overwrite) return imported;
  final seen = {for (final e in current) e.id, for (final e in current) e.text.trim()};
  return [
    ...current,
    for (final e in imported)
      if (!seen.contains(e.id) && !seen.contains(e.text.trim())) e,
  ];
}

List<GoalEntry> mergeGoals(List<GoalEntry> current, List<GoalEntry> imported, {required bool overwrite}) {
  if (overwrite) return imported;
  final seen = {for (final e in current) e.id, for (final e in current) e.title.trim()};
  return [
    ...current,
    for (final e in imported)
      if (!seen.contains(e.id) && !seen.contains(e.title.trim())) e,
  ];
}

Future<Directory> memoryBackupDir() async {
  final support = await getApplicationSupportDirectory();
  return Directory('${support.path}/memory-backups')..createSync(recursive: true);
}

Future<List<File>> listMemoryBackups() async {
  final dir = await memoryBackupDir();
  final files = dir.listSync().whereType<File>().where((f) => f.path.endsWith('.json')).toList()
    ..sort((a, b) => b.path.compareTo(a.path));
  return files;
}

/// 自动备份一天一次:今天的自动包已在就不重写。返回是否新写了一份。
Future<bool> ensureDailyMemoryBackup({DateTime? now}) async {
  final at = now ?? DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  final dir = await memoryBackupDir();
  final file = File('${dir.path}/auto-${at.year}${two(at.month)}${two(at.day)}.json');
  if (file.existsSync()) return false;
  final store = MemoryGoalsStore();
  final memory = await store.loadMemory();
  final goals = await store.loadGoals();
  await file.writeAsString('${jsonEncode(memoryBackupJson(memory, goals, now: at))}\n', flush: true);
  return true;
}
