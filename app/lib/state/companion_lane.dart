// 原话仍走 steer。回复通知只用于展示和主回合去重，没收到就由主模型回复。
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';

const companionReplySource = 'satoru-companion-reply';
const companionReplyPrefix = 'companion-lane:rpc:';

AssistantChatItem? companionReply(Message message, {int? seq, DateTime? time}) {
  if (message.source.kind != companionReplySource) return null;
  try {
    final data = jsonDecode(message.text);
    if (data case {'requestId': final String id, 'reply': final String reply}
        when id.isNotEmpty && reply.trim().isNotEmpty) {
      return AssistantChatItem(id: '$companionReplyPrefix$id', seq: seq, time: time, text: reply, reasoning: '');
    }
  } on FormatException {
    // A broken notice must never expose its internal instructions.
  }
  return null;
}

/// 陪聊结论注记的标记:旧日志里主对话隐藏,问答靠它还原显示。
const companionInjectMarker = '[satoru-companion]';

bool isCompanionInject(String text) => text.startsWith(companionInjectMarker);

/// 陪聊提示词的标记:旧隐藏 chat 会话日志里的内部文本,永不进消息流。
const companionPromptMarker = '[satoru-companion-prompt]';

/// 是否陪聊内部提示词:新版带标记;标记出现前已落盘的旧提示词靠
/// 开场白加机制句识别,她随口引用一句开场白不算。
bool isCompanionPrompt(String text) =>
    text.startsWith(companionPromptMarker) ||
    (text.startsWith('你是同一位助手的前台陪聊分身。主对话正在后台干活') && text.contains('不要提「陪聊通道」「分身」这些机制词'));

/// 陪聊的内部文本(提示词与结论注记):给模型看的,永不进消息流。
/// 注记在主对话另有还原问答气泡的路径,不走这条直接隐藏。
bool isCompanionInternalText(String text) => isCompanionInject(text) || isCompanionPrompt(text);

final _cancelPattern = RegExp(r'^(停|停下|停下来|别做了|不要做了|取消|算了别|先停|stop\b|cancel\b)[吧呀啊。！!？?\s]*$', caseSensitive: false);
// A quoted control label or “不要停下” is ordinary input. Only a direct
// request at a clause boundary should interrupt the active turn.
final _cancelPhrase = RegExp(
  r'(?:^|[，,。！!；;\n])\s*(?:麻烦|请)?你?先?(?:停下(?:来)?|停一下|别做了|不要做了|取消(?:这个|当前)?任务|取消这个|停掉这个任务)'
  r'[吧呀啊]*(?=$|[，,。！!；;\s])',
);

/// 生成中普通发送里唯一离开 steer 的情形:明确叫停。
bool isCancelInterjection(String text) {
  final t = text.trim();
  return t.isNotEmpty && (_cancelPattern.hasMatch(t) || _cancelPhrase.hasMatch(t));
}

/// 还原旧陪聊注记里的问答:本地气泡没了,靠主日志这条注记把问答
/// 重新显示。解析不了返回 null(照旧隐藏)。
({String userText, String reply})? parseCompanionInject(String text) {
  if (!isCompanionInject(text)) return null;
  final m = RegExp(r'她说:「([\s\S]*)」;前台回:「([\s\S]*)」\s*$').firstMatch(text);
  if (m == null) return null;
  return (userText: m.group(1)!, reply: m.group(2)!);
}
