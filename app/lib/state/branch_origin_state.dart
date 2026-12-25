// 普通分支的父子关系:本地存,分支顶部提示行靠它点回原对话。
//
// 引擎 fork 只在 origin='side'(旁聊)时写 header.parentSession,普通分支
// (「从这里分叉」、编辑重发/重新回答的版本子对话)header 只有
// isSeeded=true,没有父对话。壳在 fork 成功时把 child→parent 记在这里
// (SharedPreferences,存法照 side_chat_state.dart 的旁聊关系),
// 打开分支时引擎 parentSession 优先,没有再查这份本地记录。
// 关系只存本机,换主机不跟过去;原对话被删后提示行降级无名版不可点。
//
// isSeeded 只证明会话带种子历史(fork/旁聊/子代理/恢复等都可能),
// 不证明用户开过分支:拿它单独判分支会把普通会话整段历史藏掉。
// 藏上文只认有父对话证据的真分支(见 isConfirmedBranch);无证据时
// 历史全露,宁可旧分支多露上文,不藏普通会话。

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 分支提示行该点回哪个原对话:引擎记录(旁聊)优先,本地记录兜底。
///
/// [knownSessionIds] 是当前主机已加载的会话 id 全集(null = 列表还没
/// 加载出来)。原对话不在全集里(已被删/查不到)时返回 null,提示行
/// 降级无名版不可点,不假跳;列表未加载时先按记录走,标题等列表到了
/// 再补上(与旁聊此前行为一致)。
/// 真分支判据:带种子历史,且有父对话证据——引擎记的 parentSession
/// (旁聊)或壳 fork 时本地记的 child→parent(普通分支/编辑重发/
/// 重新回答)。只有 isSeeded、没有父证据的会话按普通会话全露历史;
/// 子代理有自己的父界面,永不算分支。
bool isConfirmedBranch({required bool isSeeded, String? origin, String? engineParentId, String? localParentId}) {
  if (!isSeeded || origin == 'subagent') return false;
  bool named(String? id) => id != null && id.isNotEmpty;
  return named(engineParentId) || named(localParentId);
}

String? resolveBranchParentId({String? engineParentId, String? localParentId, required Set<String>? knownSessionIds}) {
  final candidate = (engineParentId != null && engineParentId.isNotEmpty) ? engineParentId : localParentId;
  if (candidate == null || candidate.isEmpty) return null;
  if (knownSessionIds != null && !knownSessionIds.contains(candidate)) return null;
  return candidate;
}

class BranchOriginLinksController extends Notifier<Map<String, String>> {
  static const _prefsKey = 'branch_origin_links_v1';

  /// 记录有界:只留最近这么多条,超了丢最旧的(提示行降级无名版,
  /// 分支本身不受影响)。
  static const maxLinks = 500;

  bool _loaded = false;

  @override
  Map<String, String> build() {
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
      if (decoded is! Map) return;
      final links = <String, String>{};
      for (final entry in decoded.entries) {
        final child = entry.key, parent = entry.value;
        if (child is String && parent is String && child.isNotEmpty && parent.isNotEmpty && child != parent) {
          links[child] = parent;
        }
      }
      // 加载完成前刚分叉记下的关系不被旧存档盖掉。
      state = _bounded({...links, ...state});
    } on FormatException {
      // 存档坏了就当没有关系,分支本身还在,不猜。
    }
  }

  String? parentOf(String childId) => state[childId];

  /// fork 成功时记一条 child→parent;重复记同一 child 以最新为准。
  void record({required String childId, required String parentId}) {
    if (childId.isEmpty || parentId.isEmpty || childId == parentId) return;
    // 先删再加,让这条排到最新,淘汰时先丢真正旧的。
    final next = {...state}..remove(childId);
    next[childId] = parentId;
    state = _bounded(next);
    unawaited(_save());
  }

  /// 对话删除时顺带清:被删的是分支就清它的记录,被删的是原对话就清
  /// 指向它的记录(那些分支的提示行随即降级无名版)。
  void forgetSessions(Set<String> sessionIds) {
    if (sessionIds.isEmpty) return;
    final next = {
      for (final entry in state.entries)
        if (!sessionIds.contains(entry.key) && !sessionIds.contains(entry.value)) entry.key: entry.value,
    };
    if (next.length == state.length) return;
    state = next;
    unawaited(_save());
  }

  Map<String, String> _bounded(Map<String, String> links) {
    if (links.length <= maxLinks) return links;
    return Map.fromEntries(links.entries.skip(links.length - maxLinks));
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(state));
  }
}

final branchOriginLinksProvider = NotifierProvider<BranchOriginLinksController, Map<String, String>>(
  BranchOriginLinksController.new,
);
