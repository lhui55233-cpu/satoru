// 选中一键翻译:中英互译自动判向。优先走引擎的 cotTranslation 翻译包
// (可选实验包,关着就拿不到 limits);不可用时改调当前模型——开一个临时
// 会话问一句、拿完归档,会走模型额度,界面上明说。原文先打码密钥再发,
// 译文展示前同样打码。

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';

import '../diagnostics/secret_mask.dart';

/// 译文从哪来,界面据此写清走不走模型额度。
enum TranslationSource { service, model }

class MessageTranslation {
  const MessageTranslation({required this.text, required this.targetLanguage, required this.source});

  final String text;

  /// 'zh' 或 'en'。
  final String targetLanguage;
  final TranslationSource source;
}

final _han = RegExp(r'\p{Script=Han}', unicode: true);
final _latinWords = RegExp(r'\p{Script=Latin}+', unicode: true);

/// 自动判向:汉字占上风译成英文,否则译成中文。没有可译文字返回 null。
String? translationTargetFor(String text) {
  final han = _han.allMatches(text).length;
  final words = _latinWords.allMatches(text).length;
  if (han == 0 && words == 0) return null;
  return han >= words ? 'en' : 'zh';
}

/// 翻译 [rawText]。翻译包不可用或失败时落到模型;两条路都失败抛错,
/// 错误文案给人看,不编造译文。
Future<MessageTranslation> translateMessage(DshClient client, String rawText) async {
  final target = translationTargetFor(rawText);
  if (target == null) throw const FormatException('这段没有可翻译的文字');
  final text = maskSecrets(rawText.trim());
  if (text.isEmpty) throw const FormatException('这段没有可翻译的文字');
  final viaService = await _viaTranslationBundle(client, text, target);
  if (viaService != null) {
    return MessageTranslation(text: maskSecrets(viaService), targetLanguage: target, source: TranslationSource.service);
  }
  final viaModel = await _viaModel(client, text, target);
  return MessageTranslation(text: maskSecrets(viaModel), targetLanguage: target, source: TranslationSource.model);
}

/// cotTranslation 包开着才有;关着/不可用/失败都返回 null,由模型兜底。
/// 长文按包的单次上限分片顺序译,分隔原样拼回。
Future<String?> _viaTranslationBundle(DshClient client, String text, String target) async {
  const endpoint = 'cotTranslation/limits';
  if (!client.supportsEndpoint(endpoint)) return null;
  try {
    final limits = await client.cotTranslationLimits();
    if (!limits.usable) return null;
    final out = StringBuffer();
    for (final fragment in reasoningFragments(text, running: false, maxTextChars: limits.maxTextChars)) {
      out.write(
        fragment.text.trim().isEmpty
            ? fragment.text
            : await client.translateReasoning(fragment.text, targetLanguage: target, provider: limits.provider),
      );
      out.write(fragment.suffix);
    }
    final result = out.toString().trim();
    return result.isEmpty ? null : result;
  } on Object {
    return null;
  }
}

/// 临时会话问当前模型一句,拿完归档,不进对话列表常驻。
Future<String> _viaModel(DshClient client, String text, String target) async {
  final created = await client.createSession();
  final sessionId = created.sessionId;
  if (sessionId.isEmpty) throw StateError('临时会话没建起来,翻译不了');
  try {
    await client.renameSession(sessionId, '翻译').catchError((_) => '翻译');
    final answer = Completer<String>();
    final buffer = StringBuffer();
    final sub = client
        .watch(sessionId)
        .listen(
          (event) {
            if (event is AssistantMessageEvent && event.message.text.trim().isNotEmpty) {
              buffer.write(event.message.text);
            } else if (event is TurnEndedEvent && !answer.isCompleted) {
              final result = buffer.toString().trim();
              if (result.isEmpty) {
                answer.completeError(StateError('模型没给出译文'));
              } else {
                answer.complete(result);
              }
            }
          },
          onError: (Object e) {
            if (!answer.isCompleted) answer.completeError(e);
          },
        );
    try {
      final language = target == 'en' ? '英文' : '中文';
      await client.prompt(sessionId, '把下面这段文字翻译成$language。只输出译文,不要解释、不要加引号,保留原有分段。\n\n$text');
      return await answer.future.timeout(
        const Duration(seconds: 90),
        onTimeout: () => throw TimeoutException('翻译等太久了,稍后再试'),
      );
    } finally {
      await sub.cancel();
    }
  } finally {
    // 归档失败不拦译文:临时会话留在列表里也比丢译文强。
    unawaited(client.archiveSession(sessionId, stopActivity: true).catchError((_) => const <String>[]));
  }
}
