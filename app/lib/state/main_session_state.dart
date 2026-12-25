// 她自己选的主对话:全局只有一个,不分 Chat/Work。
//
// 设了主对话后:重启默认打开它、旁聊结论回带到它、主动消息
// 播种到它。再设别的自动替换,取消后回到原来的上次会话逻辑。
// 只存本机(SharedPreferences),绑当前主机——换主机不把别台的
// 会话 id 当成本机的主对话。

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'hosts_state.dart';

class MainSessionController extends Notifier<String?> {
  static const prefsKey = 'main_session_v1';

  static String hostKey(HostRef host) => '${host.kind.name}:${host.id}';

  bool _loaded = false;

  @override
  String? build() {
    // 切主机时主对话跟着主机走:别台的主对话不在这台露面。
    ref.watch(activeHostProvider);
    _loaded = false;
    unawaited(_load());
    return null;
  }

  Future<void> _load() async {
    final host = ref.read(activeHostProvider);
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted || _loaded) return;
      _loaded = true;
      final raw = prefs.getString(prefsKey);
      if (raw == null) return;
      final saved = jsonDecode(raw);
      if (saved is Map && saved['host'] == hostKey(host) && saved['sessionId'] is String) {
        state = saved['sessionId'] as String;
      }
    } catch (_) {
      // 存档读不了就当没设主对话,不猜。
    }
  }

  /// 设为主对话;同一时间只有一个,再设别的直接替换。
  void setMain(String sessionId) {
    _loaded = true;
    state = sessionId;
    unawaited(_persist(sessionId));
  }

  /// 取消主对话。
  void clearMain() {
    _loaded = true;
    state = null;
    unawaited(_persist(null));
  }

  Future<void> _persist(String? sessionId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (sessionId == null) {
        await prefs.remove(prefsKey);
      } else {
        await prefs.setString(
          prefsKey,
          jsonEncode({'host': hostKey(ref.read(activeHostProvider)), 'sessionId': sessionId}),
        );
      }
    } catch (_) {}
  }
}

final mainSessionProvider = NotifierProvider<MainSessionController, String?>(MainSessionController.new);
