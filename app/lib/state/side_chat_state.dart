// AI 开的旁聊与主对话的父子关系:本地存,抽屉里可辨认,后台跑完结论回主对话。
//
// 旁聊是独立会话,不拉群聊:主 Agent 只派活,结论由壳在回合结束时
// 汇总成一条消息发回主对话。关系只存本机(SharedPreferences),
// 引擎会话本身不带父子字段,换主机时关系不跟过去。

import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'settings_state.dart' show sideChatVisibilityKey;

enum SideChatStatus { running, done, failed, goto, withheld }

class SideChatLink {
  const SideChatLink({
    required this.childId,
    required this.parentId,
    required this.title,
    required this.task,
    required this.status,
    required this.createdAt,
    this.conclusion,
  });

  final String childId;
  final String parentId;
  final String title;
  final String task;
  final SideChatStatus status;
  final DateTime createdAt;
  final String? conclusion;

  SideChatLink copyWith({SideChatStatus? status, String? conclusion}) => SideChatLink(
    childId: childId,
    parentId: parentId,
    title: title,
    task: task,
    status: status ?? this.status,
    createdAt: createdAt,
    conclusion: conclusion ?? this.conclusion,
  );

  Map<String, Object?> toJson() => {
    'childId': childId,
    'parentId': parentId,
    'title': title,
    'task': task,
    'status': status.name,
    'createdAt': createdAt.millisecondsSinceEpoch,
    'conclusion': conclusion,
  };

  static SideChatLink? fromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final childId = json['childId'], parentId = json['parentId'];
    final title = json['title'], task = json['task'], createdAt = json['createdAt'];
    if (childId is! String || parentId is! String || title is! String || task is! String || createdAt is! int) {
      return null;
    }
    final status = SideChatStatus.values.where((s) => s.name == json['status']).firstOrNull ?? SideChatStatus.done;
    final conclusion = json['conclusion'];
    return SideChatLink(
      childId: childId,
      parentId: parentId,
      title: title,
      task: task,
      status: status,
      createdAt: DateTime.fromMillisecondsSinceEpoch(createdAt),
      conclusion: conclusion is String ? conclusion : null,
    );
  }
}

/// 结论回带文案:标明来自哪个旁聊,失败明说,不装成功。
String buildSideChatReport(SideChatLink link, {required String? conclusion, required String? failure}) {
  final head = '【旁聊「${link.title}」汇报】';
  if (failure != null) return '$head\n派的活没跑成：$failure\n任务：${link.task}';
  final body = (conclusion ?? '').trim();
  return '$head\n${body.isEmpty ? '跑完了，但没有留下结论正文，去旁聊里看详情。' : body}';
}

class SideChatLinksController extends Notifier<Map<String, SideChatLink>> {
  static const _prefsKey = 'side_chat_links_v1';
  bool _loaded = false;

  @override
  Map<String, SideChatLink> build() {
    unawaited(_load());
    return const {};
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (!ref.mounted || _loaded) return;
    _loaded = true;
    final raw = prefs.getString(_prefsKey);
    if (raw == null) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      final links = <String, SideChatLink>{};
      for (final entry in decoded) {
        final link = SideChatLink.fromJson(entry);
        if (link != null) links[link.childId] = link;
      }
      // 加载完成前刚开的旁聊不被旧存档盖掉。
      state = {...links, ...state};
    } on FormatException {
      // 存档坏了就当没有关系,旁聊本身还在,不猜。
    }
  }

  SideChatLink? parentOf(String childId) => state[childId];

  List<SideChatLink> childrenOf(String parentId) =>
      state.values.where((l) => l.parentId == parentId).toList()..sort((a, b) => a.createdAt.compareTo(b.createdAt));

  void record(SideChatLink link) {
    state = {...state, link.childId: link};
    unawaited(_save());
  }

  /// 回带去重闸:只有 running 能 settle,已汇报过返回 false 不再发。
  bool trySettle(String childId, {required SideChatStatus status, String? conclusion}) {
    final link = state[childId];
    if (link == null || link.status != SideChatStatus.running) return false;
    state = {...state, childId: link.copyWith(status: status, conclusion: conclusion)};
    unawaited(_save());
    return true;
  }

  void settle(String childId, {required SideChatStatus status, String? conclusion}) =>
      trySettle(childId, status: status, conclusion: conclusion);

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode([for (final l in state.values) l.toJson()]));
  }
}

final sideChatLinksProvider = NotifierProvider<SideChatLinksController, Map<String, SideChatLink>>(
  SideChatLinksController.new,
);

/// 抽屉旁聊行副标题:带状态,她一眼看清干活中还是已汇报。
String sideChatRelationLabel(SideChatStatus status) => switch (status) {
  SideChatStatus.running => '旁聊 · 干活中',
  SideChatStatus.withheld => '旁聊 · 已结束，未分享',
  SideChatStatus.done => '旁聊 · 已汇报',
  SideChatStatus.failed => '旁聊 · 没跑成',
  SideChatStatus.goto => '旁聊 · 来自主对话',
};

/// 后台旁聊的结论回带:盯旁聊回合结束,取最后一条助手正文,
/// 汇总发回主对话。失败(回合报错/被打断/盯不住)也发,明说没跑成。
/// [claimSettled] 是去重闸:发汇报前先认领,已被别的盯梢汇报过就不再发。
/// [recover] 为杀 App 后恢复盯梢:快照里回合已结束的直接补发。
Future<void> watchSideChatConclusion({
  required DshClient client,
  required SideChatLink link,
  required bool Function(SideChatStatus status, String? conclusion) claimSettled,
  bool recover = false,
}) async {
  String? lastText;
  String? failure;

  Future<void> report() async {
    // Decide at delivery, including watches recovered after a restart.
    // An unset preference leaves the existing reporting flow untouched.
    if ((await SharedPreferences.getInstance()).getBool(sideChatVisibilityKey) == false) {
      claimSettled(SideChatStatus.withheld, null);
      return;
    }
    final status = failure == null ? SideChatStatus.done : SideChatStatus.failed;
    if (!claimSettled(status, lastText)) return;
    try {
      await client.prompt(link.parentId, buildSideChatReport(link, conclusion: lastText, failure: failure));
    } catch (_) {
      // 主对话也发不进去时只落状态,不再重试刷屏。
    }
  }

  String? turnFailure(TurnEndReason reason) => reason.isCompleted
      ? null
      : reason.isError
      ? '回合报错${reason.error?.message == null ? '' : '：${reason.error!.message}'}'
      : '回合被打断（${reason.kind}）';

  try {
    await for (final event in client.watch(link.childId)) {
      switch (event) {
        case SessionSnapshotEvent(:final events, :final activeAttempt):
          TurnEndedEvent? ended;
          for (final e in events) {
            if (e is AssistantMessageEvent && e.message.text.trim().isNotEmpty) lastText = e.message.text;
            if (e is TurnStartedEvent) ended = null;
            if (e is TurnEndedEvent) ended = e;
          }
          // 恢复盯梢:快照里最后一轮已结束且没在流式生成,补发汇报。
          if (recover && ended != null && activeAttempt == null) {
            failure = turnFailure(ended.reason);
            await report();
            return;
          }
        case AssistantMessageEvent(:final message):
          if (message.text.trim().isNotEmpty) lastText = message.text;
        case TurnEndedEvent(:final reason):
          failure = turnFailure(reason);
          await report();
          return;
        default:
          break;
      }
    }
    failure = '旁聊事件流断了，结论没盯到';
  } catch (e) {
    failure = '盯旁聊结论时出错：$e';
  }
  await report();
}

/// 启动恢复盯梢:扫落盘的 running 旁聊重新挂盯,已结束的补发(去重闸防双发)。
void recoverSideChatWatches({
  required DshClient client,
  required Iterable<SideChatLink> links,
  required bool Function(String childId, SideChatStatus status, String? conclusion) claimSettled,
}) {
  for (final link in links.where((l) => l.status == SideChatStatus.running)) {
    unawaited(
      watchSideChatConclusion(
        client: client,
        link: link,
        recover: true,
        claimSettled: (status, conclusion) => claimSettled(link.childId, status, conclusion),
      ),
    );
  }
}
