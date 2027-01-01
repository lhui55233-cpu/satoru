// 双模式:Chat(chat 预设,气泡式一条一条发)与 Work(standard 预设,
// 工具流)。开关在左边栏顶部;选择记住,新对话按它开,列表只显示这边。
// 老对话模式定死:切换是切到另一边的对话,不改本对话预设。

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum ChatMode {
  chat('chat'),
  work('standard');

  const ChatMode(this.presetId);

  /// 对应的 Agent 预设 id。
  final String presetId;

  /// 预设能定死的模式;缺失/未知预设(冷会话投影降级、自定义预设)返回
  /// null,表示不知道——不能默认判 Work,否则整批会话被藏进 Work 那边。
  static ChatMode? knownFromPreset(String? presetId) => switch (presetId) {
    'chat' => chat,
    'standard' => work,
    _ => null,
  };
}

/// 记住的模式,默认 Chat:简单事不进 Work 工具流。
class ChatModeNotifier extends Notifier<ChatMode> {
  static const preferenceKey = 'chat_mode_v2';

  bool _touched = false;

  @override
  ChatMode build() {
    unawaited(_restore());
    return ChatMode.chat;
  }

  Future<void> _restore() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(preferenceKey);
      if (!_touched && ref.mounted && raw != null) {
        state = ChatMode.values.asNameMap()[raw] ?? ChatMode.chat;
      }
    } catch (_) {
      // 无偏好后端(测试):保持默认。
    }
  }

  void select(ChatMode mode) {
    _touched = true;
    state = mode;
    unawaited(() async {
      try {
        await (await SharedPreferences.getInstance()).setString(preferenceKey, mode.name);
      } catch (_) {}
    }());
  }
}

final chatModeProvider = NotifierProvider<ChatModeNotifier, ChatMode>(ChatModeNotifier.new);

/// 简单请求:分享、打开应用、日常一句话。这类不进 Work 工具流,
/// 按 Chat 发;分享更不发给模型,直接走系统分享(见 chat_screen)。
bool isShareRequest(String text) {
  final t = text.trim();
  if (t.length > 40) return false;
  if (RegExp(r'文件|代码|脚本|改|写|生成|做一个|链接|网址|http').hasMatch(t)) return false;
  return RegExp(r'^(帮我|请|麻烦)?(分享|转发|发给朋友|发出去|分享一下|分享给)').hasMatch(t) ||
      RegExp(r'(分享|转发)(一下|出去|给朋友|给别人)?[吧呀啊。！!？?]*$').hasMatch(t);
}

bool isSimpleRequest(String text) {
  final t = text.trim();
  if (t.isEmpty || t.length > 60) return false;
  if (isShareRequest(t)) return true;
  if (RegExp(r'代码|脚本|文件|改一下|修|bug|部署|安装插件|写个|做个|生成|分析|查一下日志').hasMatch(t)) {
    return false;
  }
  return RegExp(r'^(打开|开启|启动|你是谁|你好|嗨|在吗|谢谢|几点|今天|天气|讲个|唱|提醒我|设个闹钟|打电话|发短信)').hasMatch(t);
}
