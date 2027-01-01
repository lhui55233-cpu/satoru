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

/// 同时间同内容的主动消息算重复:只提示,不自动删。
List<List<ScheduleTask>> duplicateSchedules(List<ScheduleTask> tasks) {
  final groups = <String, List<ScheduleTask>>{};
  for (final task in tasks.where((t) => t.active)) {
    final when = task.time ?? task.expression ?? task.scheduledAt?.toIso8601String() ?? task.kind;
    final key = '$when|${task.prompt.trim().replaceAll(RegExp(r'\s+'), ' ')}';
    (groups[key] ??= []).add(task);
  }
  return [
    for (final group in groups.values)
      if (group.length > 1) group,
  ];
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
