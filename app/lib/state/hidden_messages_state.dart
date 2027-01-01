// 删除单条消息:引擎历史是 append-only 的 jsonl,没有删单条的接口,
// 所以删除是本地隐藏——记住被删消息的 seq,列表派生时滤掉。
// 重启/重连后隐藏记录还在,消息不会回来;引擎里记录仍在,上下文插件按登记表过滤,AI 不再读它。只存本机(SharedPreferences),绑主机+
// 会话,换主机不串。

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'hosts_state.dart';

class HiddenMessagesController extends Notifier<Map<String, Set<int>>> {
  static const prefsKey = 'hidden_messages_v1';

  static String keyFor(HostRef host, String sessionId) => '${host.kind.name}:${host.id}|$sessionId';

  bool _loaded = false;

  @override
  Map<String, Set<int>> build() {
    unawaited(_load());
    return const {};
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted || _loaded) return;
      _loaded = true;
      final raw = prefs.getString(prefsKey);
      if (raw == null) return;
      final saved = jsonDecode(raw);
      if (saved is! Map) return;
      // 加载完成前刚删的不能被存档盖掉:两边取并集。
      final merged = <String, Set<int>>{
        for (final e in state.entries) e.key: {...e.value},
      };
      for (final entry in saved.entries) {
        if (entry.key is! String || entry.value is! List) continue;
        merged.putIfAbsent(entry.key as String, () => {}).addAll([
          for (final seq in entry.value as List)
            if (seq is int) seq,
        ]);
      }
      state = merged;
    } catch (_) {
      // 存档读不了就当没删过,不猜。
    }
  }

  /// 隐藏当前主机 [sessionId] 里 seq 为 [seq] 的消息,立即生效并落盘。
  void hide(String sessionId, int seq) {
    final key = keyFor(ref.read(activeHostProvider), sessionId);
    final current = state[key] ?? const <int>{};
    if (current.contains(seq)) return;
    state = {
      ...state,
      key: {...current, seq},
    };
    unawaited(_persist());
  }

  /// 撤回删除:取消隐藏并落盘。
  void unhide(String sessionId, int seq) {
    final key = keyFor(ref.read(activeHostProvider), sessionId);
    final current = state[key];
    if (current == null || !current.contains(seq)) return;
    state = {
      ...state,
      key: {...current}..remove(seq),
    };
    unawaited(_persist());
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefsKey, jsonEncode({for (final e in state.entries) e.key: e.value.toList()..sort()}));
    } catch (_) {}
  }
}

final hiddenMessagesProvider = NotifierProvider<HiddenMessagesController, Map<String, Set<int>>>(
  HiddenMessagesController.new,
);

/// 编辑消息原地重发:引擎日志 append-only 不能改写,壳把被编辑消息及其后
/// 当时已有的历史整段藏掉(区间 [from, through]),新发的编辑版 seq 更大
/// 不在区间内照常显示。区间落盘,重启后旧段仍藏、新段还在,不产生分支。
class EditedRangesController extends Notifier<Map<String, List<(int, int)>>> {
  static const prefsKey = 'edited_ranges_v1';
  bool _loaded = false;
  @override
  Map<String, List<(int, int)>> build() {
    unawaited(_load());
    return const {};
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted || _loaded) return;
      _loaded = true;
      final raw = prefs.getString(prefsKey);
      if (raw == null) return;
      final saved = jsonDecode(raw);
      if (saved is! Map) return;
      final merged = <String, List<(int, int)>>{
        for (final e in state.entries) e.key: [...e.value],
      };
      for (final entry in saved.entries) {
        if (entry.key is! String || entry.value is! List) continue;
        final list = merged.putIfAbsent(entry.key as String, () => []);
        for (final r in entry.value as List) {
          if (r is List && r.length == 2 && r[0] is int && r[1] is int) {
            final range = (r[0] as int, r[1] as int);
            if (!list.contains(range)) list.add(range);
          }
        }
      }
      state = merged;
    } catch (_) {}
  }

  void hideRange(String sessionId, int from, int through, {HostRef? host}) {
    if (through < from) return;
    final key = HiddenMessagesController.keyFor(host ?? ref.read(activeHostProvider), sessionId);
    final current = state[key] ?? const <(int, int)>[];
    if (current.contains((from, through))) return;
    state = {
      ...state,
      key: [...current, (from, through)],
    };
    unawaited(_persist());
  }

  void removeRange(String sessionId, int from, int through, {HostRef? host}) {
    final key = HiddenMessagesController.keyFor(host ?? ref.read(activeHostProvider), sessionId);
    final current = state[key];
    if (current == null) return;
    state = {
      ...state,
      key: [
        for (final r in current)
          if (r != (from, through)) r,
      ],
    };
    unawaited(_persist());
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        prefsKey,
        jsonEncode({
          for (final e in state.entries)
            e.key: [
              for (final r in e.value) [r.$1, r.$2],
            ],
        }),
      );
    } catch (_) {}
  }
}

final editedRangesProvider = NotifierProvider<EditedRangesController, Map<String, List<(int, int)>>>(
  EditedRangesController.new,
);

/// 编辑 AI 发出的消息:引擎日志 append-only 不能改写,壳把编辑版按
/// 主机+会话+seq 落盘,列表派生时原地替换正文,重启还在。引擎里
/// 原文仍在,模型上下文读的仍是原文,不假装改了历史。
class EditedAssistantMessagesController extends Notifier<Map<String, Map<int, String>>> {
  static const prefsKey = 'edited_assistant_messages_v1';
  bool _loaded = false;
  @override
  Map<String, Map<int, String>> build() {
    unawaited(_load());
    return const {};
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted || _loaded) return;
      _loaded = true;
      final raw = prefs.getString(prefsKey);
      if (raw == null) return;
      final saved = jsonDecode(raw);
      if (saved is! Map) return;
      final merged = <String, Map<int, String>>{
        for (final e in state.entries) e.key: {...e.value},
      };
      for (final entry in saved.entries) {
        if (entry.key is! String || entry.value is! Map) continue;
        final map = merged.putIfAbsent(entry.key as String, () => {});
        for (final e in (entry.value as Map).entries) {
          final seq = int.tryParse('${e.key}');
          if (seq != null && e.value is String) map.putIfAbsent(seq, () => e.value as String);
        }
      }
      state = merged;
    } catch (_) {}
  }

  void edit(String sessionId, int seq, String text, {HostRef? host}) {
    final key = HiddenMessagesController.keyFor(host ?? ref.read(activeHostProvider), sessionId);
    state = {
      ...state,
      key: {...?state[key], seq: text},
    };
    unawaited(_persist());
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        prefsKey,
        jsonEncode({
          for (final e in state.entries) e.key: {for (final m in e.value.entries) '${m.key}': m.value},
        }),
      );
    } catch (_) {}
  }
}

final editedAssistantMessagesProvider =
    NotifierProvider<EditedAssistantMessagesController, Map<String, Map<int, String>>>(
      EditedAssistantMessagesController.new,
    );
