// 工作区 Git 状态(只读):桥在宿主跑 git status --porcelain 解析
// (runtime/bridge/.../control/git-status.js),壳经 /dsh-go/v1/git-status 取。
// 不是仓库明说;只展示,不做提交推送。

import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connection_state.dart';

class GitFileChange {
  const GitFileChange({required this.status, required this.category, required this.path, this.origPath});

  final String status;

  /// modified / added / deleted / renamed / untracked / conflicted。
  final String category;
  final String path;
  final String? origPath;

  String get label => switch (category) {
    'added' => '新增',
    'deleted' => '删除',
    'renamed' => '改名',
    'untracked' => '未跟踪',
    'conflicted' => '冲突',
    _ => '改动',
  };
}

class GitStatus {
  const GitStatus({
    required this.isRepo,
    this.branch,
    this.ahead = 0,
    this.behind = 0,
    this.counts = const {},
    this.total = 0,
    this.files = const [],
    this.truncated = false,
  });

  factory GitStatus.fromJson(Map<String, Object?> json) {
    final counts = json['counts'];
    return GitStatus(
      isRepo: json['isRepo'] == true,
      branch: json['branch'] as String?,
      ahead: (json['ahead'] as num?)?.toInt() ?? 0,
      behind: (json['behind'] as num?)?.toInt() ?? 0,
      counts: {
        if (counts is Map)
          for (final MapEntry(:key, :value) in counts.entries)
            if (key is String && value is num) key: value.toInt(),
      },
      total: (json['total'] as num?)?.toInt() ?? 0,
      files: [
        for (final f in (json['files'] as List? ?? const []))
          if (f is Map && f['path'] is String)
            GitFileChange(
              status: f['status'] as String? ?? '',
              category: f['category'] as String? ?? 'modified',
              path: f['path'] as String,
              origPath: f['origPath'] as String?,
            ),
      ],
      truncated: json['truncated'] == true,
    );
  }

  final bool isRepo;
  final String? branch;
  final int ahead;
  final int behind;
  final Map<String, int> counts;
  final int total;
  final List<GitFileChange> files;
  final bool truncated;

  bool get clean => isRepo && total == 0;

  /// 「改动 3 · 新增 1 · 未跟踪 2」,干净时「工作区干净」。
  String get summary {
    if (!isRepo) return '不是 Git 仓库';
    if (clean) return '工作区干净';
    const labels = {
      'modified': '改动',
      'added': '新增',
      'deleted': '删除',
      'renamed': '改名',
      'untracked': '未跟踪',
      'conflicted': '冲突',
    };
    return [
      for (final entry in labels.entries)
        if ((counts[entry.key] ?? 0) > 0) '${entry.value} ${counts[entry.key]}',
    ].join(' · ');
  }
}

/// 按工作区路径取 Git 状态;路径变了或手动刷新时 invalidate。
final gitStatusProvider = FutureProvider.autoDispose.family<GitStatus, String>((ref, path) async {
  final client = ref.watch(activeConnectionProvider).value?.client;
  if (client == null || !client.canReachDshGo) throw StateError('还没连上引擎');
  final response = await client.connection.postJson('/dsh-go/v1/git-status', {
    'path': path,
  }, timeout: const Duration(seconds: 15));
  final json = jsonDecode(response.text);
  if (response.statusCode != 200) {
    final error = json is Map ? json['error'] : null;
    final message = error is Map ? error['message'] : null;
    throw StateError(message is String ? message : 'Git 状态读取失败');
  }
  return GitStatus.fromJson((json as Map).cast<String, Object?>());
});
