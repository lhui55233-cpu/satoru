import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'archive_guard.dart';

/// 工作台任务板:主管派活、员工按块干、主管验收。本地持久化同便利贴,
/// 损坏值隔离不覆盖。账号连接与真执行后接,本层只管任务状态。
const String kWorkbenchPrefsKey = 'workbench.tasks.v1';

enum WorkTaskStatus {
  queued('queued', '待派'),
  running('running', '干活中'),
  review('review', '等验收'),
  done('done', '已完成'),
  failed('failed', '失败');

  const WorkTaskStatus(this.storageValue, this.label);
  final String storageValue;
  final String label;

  static WorkTaskStatus fromStorage(String? v) => WorkTaskStatus.values.firstWhere(
    (s) => s.storageValue == v,
    orElse: () => WorkTaskStatus.queued,
  );
}

/// 员工按块分(她定)。
enum WorkLane {
  ui('ui', 'UI'),
  feature('feature', '功能'),
  terminalFiles('terminal_files', '终端文件'),
  armor('armor', '破甲崽'),
  roughDs('rough_ds', '粗活 DS');

  const WorkLane(this.storageValue, this.label);
  final String storageValue;
  final String label;

  static WorkLane fromStorage(String? v) =>
      WorkLane.values.firstWhere((l) => l.storageValue == v, orElse: () => WorkLane.feature);
}

/// 派活方式:网页派活(后台浏览器登账号)/ API 派活(密钥池)。
enum DispatchRoute {
  web('web', '网页派活'),
  api('api', 'API 派活');

  const DispatchRoute(this.storageValue, this.label);
  final String storageValue;
  final String label;

  static DispatchRoute fromStorage(String? v) =>
      DispatchRoute.values.firstWhere((r) => r.storageValue == v, orElse: () => DispatchRoute.api);
}

@immutable
class WorkCheckItem {
  const WorkCheckItem({required this.text, this.checked = false});
  final String text;
  final bool checked;
  WorkCheckItem copyWith({bool? checked}) => WorkCheckItem(text: text, checked: checked ?? this.checked);
  Map<String, Object?> toJson() => {'text': text, 'checked': checked};
  static WorkCheckItem? fromJson(Object? raw) {
    if (raw is String && raw.trim().isNotEmpty) return WorkCheckItem(text: raw.trim());
    if (raw is Map && raw['text'] is String && (raw['text'] as String).trim().isNotEmpty) {
      return WorkCheckItem(text: (raw['text'] as String).trim(), checked: raw['checked'] == true);
    }
    return null;
  }
}

@immutable
class WorkTimelineEntry {
  const WorkTimelineEntry({required this.at, required this.text});
  final DateTime at;
  final String text;
  Map<String, Object?> toJson() => {'at': at.toIso8601String(), 'text': text};
  static WorkTimelineEntry? fromJson(Object? raw) {
    if (raw is! Map || raw['text'] is! String) return null;
    return WorkTimelineEntry(
      at: DateTime.tryParse(raw['at'] is String ? raw['at'] as String : '') ?? DateTime.fromMillisecondsSinceEpoch(0),
      text: raw['text'] as String,
    );
  }
}

@immutable
class WorkTask {
  const WorkTask({
    required this.id,
    required this.title,
    required this.detail,
    required this.lane,
    required this.route,
    required this.repo,
    required this.status,
    required this.reviewNote,
    required this.createdAt,
    required this.updatedAt,
    this.checklist = const [],
    this.timeline = const [],
    this.failureReason = '',
    this.dependsOnId = '',
    this.tokens = 0,
  });

  final String id;
  final String title;
  final String detail;
  final WorkLane lane;
  final DispatchRoute route;

  /// 同一仓库排队:同 repo 的 running 任务只许一个,其余建卡时标排队。
  final String repo;
  final WorkTaskStatus status;

  /// 主管审核备注(验收/打回时写)。
  final String reviewNote;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<WorkCheckItem> checklist;
  final List<WorkTimelineEntry> timeline;
  final String failureReason;

  /// 前置任务 id:未完成时不许开始(依赖排队)。
  final String dependsOnId;

  /// 消耗只记 token(她定不算金额);0 显示未统计。
  final int tokens;

  WorkTask copyWith({WorkTaskStatus? status, String? reviewNote, DateTime? updatedAt, List<WorkCheckItem>? checklist, List<WorkTimelineEntry>? timeline, String? failureReason}) => WorkTask(
    id: id,
    title: title,
    detail: detail,
    lane: lane,
    route: route,
    repo: repo,
    status: status ?? this.status,
    reviewNote: reviewNote ?? this.reviewNote,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    checklist: checklist ?? this.checklist,
    timeline: timeline ?? this.timeline,
    failureReason: failureReason ?? this.failureReason,
    dependsOnId: dependsOnId,
    tokens: tokens,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'detail': detail,
    'lane': lane.storageValue,
    'route': route.storageValue,
    'repo': repo,
    'status': status.storageValue,
    'reviewNote': reviewNote,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
    'checklist': [for (final c in checklist) c.toJson()],
    'timeline': [for (final e in timeline) e.toJson()],
    'failureReason': failureReason,
    'dependsOnId': dependsOnId,
    'tokens': tokens,
  };

  static WorkTask? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final title = raw['title'];
    if (id is! String || title is! String || title.trim().isEmpty) return null;
    DateTime parse(Object? v) => DateTime.tryParse(v is String ? v : '') ?? DateTime.fromMillisecondsSinceEpoch(0);
    return WorkTask(
      id: id,
      title: title,
      detail: raw['detail'] is String ? raw['detail'] as String : '',
      lane: WorkLane.fromStorage(raw['lane'] as String?),
      route: DispatchRoute.fromStorage(raw['route'] as String?),
      repo: raw['repo'] is String ? raw['repo'] as String : '',
      status: WorkTaskStatus.fromStorage(raw['status'] as String?),
      reviewNote: raw['reviewNote'] is String ? raw['reviewNote'] as String : '',
      createdAt: parse(raw['createdAt']),
      updatedAt: parse(raw['updatedAt']),
      checklist: [
        if (raw['checklist'] is List)
          for (final c in raw['checklist'] as List) ?WorkCheckItem.fromJson(c),
      ],
      timeline: [
        if (raw['timeline'] is List)
          for (final e in raw['timeline'] as List) ?WorkTimelineEntry.fromJson(e),
        // 旧数据只有 reviewNote 一字段:迁成一条历史备注,不丢。
        if (raw['timeline'] is! List && raw['reviewNote'] is String && (raw['reviewNote'] as String).trim().isNotEmpty)
          WorkTimelineEntry(at: parse(raw['updatedAt']), text: '审核备注:${raw['reviewNote']}'),
      ],
      failureReason: raw['failureReason'] is String ? raw['failureReason'] as String : '',
      dependsOnId: raw['dependsOnId'] is String ? raw['dependsOnId'] as String : '',
      tokens: raw['tokens'] is int ? raw['tokens'] as int : 0,
    );
  }
}

/// 同仓库已有 running 时,新任务只能排队(待派),不许并行改同一仓库。
bool workbenchRepoBusy(Iterable<WorkTask> tasks, String repo, {String? exceptId}) {
  if (repo.trim().isEmpty) return false;
  return tasks.any((t) => t.id != exceptId && t.repo == repo && t.status == WorkTaskStatus.running);
}

/// 首页默认列:等验收有卡先停等验收,没有停待派(她批准)。
WorkTaskStatus workbenchDefaultTab(Iterable<WorkTask> tasks) =>
    tasks.any((t) => t.status == WorkTaskStatus.review) ? WorkTaskStatus.review : WorkTaskStatus.queued;

/// 前置任务还没完成(或已删视为解除)。
bool workbenchDependencyBlocked(Iterable<WorkTask> tasks, WorkTask task) {
  if (task.dependsOnId.isEmpty) return false;
  final dep = tasks.where((t) => t.id == task.dependsOnId).firstOrNull;
  return dep != null && dep.status != WorkTaskStatus.done;
}

List<WorkTask> workbenchByStatus(Iterable<WorkTask> tasks, WorkTaskStatus status) {
  final list = tasks.where((t) => t.status == status).toList()
    ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  return List.unmodifiable(list);
}

class WorkbenchRepository {
  WorkbenchRepository({Future<SharedPreferences> Function()? preferencesLoader})
    : _preferencesLoader = preferencesLoader ?? SharedPreferences.getInstance;

  final Future<SharedPreferences> Function() _preferencesLoader;

  Future<List<WorkTask>> load() async {
    final preferences = await _preferencesLoader();
    final String? raw;
    try {
      raw = preferences.getString(kWorkbenchPrefsKey);
    } catch (_) {
      return const <WorkTask>[];
    }
    final decoded = decodeArchive(raw, archiveListEntries, WorkTask.fromJson);
    if (decoded.corrupt) {
      await quarantinePrefsArchive(preferences, kWorkbenchPrefsKey, raw!);
    }
    return List.unmodifiable(decoded.entries);
  }

  Future<void> save(List<WorkTask> tasks) async {
    final preferences = await _preferencesLoader();
    final invalidRaw = await guardPrefsArchiveSave(
      preferences,
      kWorkbenchPrefsKey,
      archiveListEntries,
      WorkTask.fromJson,
    );
    if (invalidRaw == null) return;
    await preferences.setString(
      kWorkbenchPrefsKey,
      jsonEncode(<Object?>[for (final t in tasks) t.toJson(), ...invalidRaw]),
    );
  }
}

final workbenchRepositoryProvider = Provider<WorkbenchRepository>((ref) => WorkbenchRepository());

final workbenchProvider = AsyncNotifierProvider<WorkbenchNotifier, List<WorkTask>>(WorkbenchNotifier.new);

class WorkbenchNotifier extends AsyncNotifier<List<WorkTask>> {
  @override
  Future<List<WorkTask>> build() => ref.read(workbenchRepositoryProvider).load();

  Future<List<WorkTask>> _current() async => state.value ?? await future;

  Future<void> _commit(List<WorkTask> tasks) async {
    state = AsyncData(List.unmodifiable(tasks));
    await ref.read(workbenchRepositoryProvider).save(tasks);
  }

  Future<WorkTask> dispatch({
    required String title,
    required String detail,
    required WorkLane lane,
    required DispatchRoute route,
    required String repo,
    List<String> checklist = const [],
    String dependsOnId = '',
  }) async {
    final current = await _current();
    final now = DateTime.now();
    final task = WorkTask(
      id: '${now.microsecondsSinceEpoch}_${current.length}',
      title: title.trim(),
      detail: detail.trim(),
      lane: lane,
      route: route,
      repo: repo.trim(),
      status: WorkTaskStatus.queued,
      reviewNote: '',
      createdAt: now,
      updatedAt: now,
      checklist: [for (final c in checklist) if (c.trim().isNotEmpty) WorkCheckItem(text: c.trim())],
      timeline: [WorkTimelineEntry(at: now, text: '建卡进待派')],
      dependsOnId: dependsOnId,
    );
    await _commit([task, ...current]);
    return task;
  }

  /// 状态流转;同仓库已有 running 时拒绝转 running(排队),返回 false。
  Future<bool> move(String id, WorkTaskStatus status, {String? reviewNote}) async {
    final current = await _current();
    final task = current.where((t) => t.id == id).firstOrNull;
    if (task == null) return false;
    if (status == WorkTaskStatus.running &&
        (workbenchRepoBusy(current, task.repo, exceptId: id) || workbenchDependencyBlocked(current, task))) {
      return false;
    }
    final now = DateTime.now();
    final note = reviewNote?.trim() ?? '';
    await _commit([
      for (final t in current)
        if (t.id == id)
          t.copyWith(
            status: status,
            reviewNote: reviewNote,
            updatedAt: now,
            failureReason: status == WorkTaskStatus.failed ? note : (status == WorkTaskStatus.queued ? '' : t.failureReason),
            timeline: [
              ...t.timeline,
              WorkTimelineEntry(at: now, text: note.isEmpty ? '流转到${status.label}' : '流转到${status.label}:$note'),
            ],
          )
        else
          t,
    ]);
    return true;
  }

  Future<void> toggleCheck(String id, int index, bool checked) async {
    final current = await _current();
    await _commit([
      for (final t in current)
        if (t.id == id)
          t.copyWith(
            checklist: [
              for (var i = 0; i < t.checklist.length; i++)
                i == index ? t.checklist[i].copyWith(checked: checked) : t.checklist[i],
            ],
            updatedAt: DateTime.now(),
          )
        else
          t,
    ]);
  }

  Future<void> remove(String id) async {
    final current = await _current();
    await _commit([
      for (final t in current)
        if (t.id != id) t,
    ]);
  }
}
