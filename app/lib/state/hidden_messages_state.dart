// 删除单条消息:引擎历史是 append-only 的 jsonl,没有删单条的接口,
// 所以删除是本地隐藏——记住被删消息的 seq,列表派生时滤掉。
// 重启/重连后隐藏记录还在,消息不会回来;引擎里记录仍在,AI 仍能
// 看到它(确认弹窗里明说)。只存本机(SharedPreferences),绑主机+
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
