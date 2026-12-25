// 图片理解(本体功能,不是插件):纯文本模型拒收图片时,先调一个
// OpenAI 兼容的视觉模型把图转成文字描述,再把描述随消息发过去。
// 多模态模型不拒图,走不到这里,不重复转。视觉接口与密钥在
// 设置›图片理解里配,多把密钥轮换;没配或转失败回落原来的
// 「图片当文件发」。密钥只存本机 SharedPreferences,不进日志。

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class VisionConfig {
  const VisionConfig({this.enabled = true, this.baseUrl = '', this.model = '', this.keys = const []});

  final bool enabled;

  /// OpenAI 兼容接口根地址,如 https://api.siliconflow.cn/v1。
  final String baseUrl;
  final String model;

  /// 一行一把,轮换用。
  final List<String> keys;

  bool get ready => enabled && baseUrl.trim().isNotEmpty && model.trim().isNotEmpty && keys.isNotEmpty;

  VisionConfig copyWith({bool? enabled, String? baseUrl, String? model, List<String>? keys}) => VisionConfig(
    enabled: enabled ?? this.enabled,
    baseUrl: baseUrl ?? this.baseUrl,
    model: model ?? this.model,
    keys: keys ?? this.keys,
  );

  Map<String, Object?> toJson() => {'enabled': enabled, 'baseUrl': baseUrl, 'model': model, 'keys': keys};

  factory VisionConfig.fromJson(Map<String, Object?> json) => VisionConfig(
    enabled: json['enabled'] != false,
    baseUrl: json['baseUrl'] is String ? json['baseUrl'] as String : '',
    model: json['model'] is String ? json['model'] as String : '',
    keys: [
      if (json['keys'] is List)
        for (final k in json['keys'] as List)
          if (k is String && k.trim().isNotEmpty) k.trim(),
    ],
  );
}

/// 常用视觉接口预设:点一下填地址和模型,密钥自己粘。
const visionPresets = <({String name, String baseUrl, String model})>[
  (name: '硅基流动 Qwen2.5-VL', baseUrl: 'https://api.siliconflow.cn/v1', model: 'Qwen/Qwen2.5-VL-72B-Instruct'),
  (name: '智谱 GLM-4V', baseUrl: 'https://open.bigmodel.cn/api/paas/v4', model: 'glm-4v-flash'),
  (name: '阿里云百炼 Qwen-VL', baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1', model: 'qwen-vl-max'),
  (name: 'OpenAI GPT-4o mini', baseUrl: 'https://api.openai.com/v1', model: 'gpt-4o-mini'),
];

const visionPrompt =
    '仔细看这张图片,用中文写一份给纯文本模型看的描述:画面内容、所有文字逐字抄出、'
    '布局与颜色、关键细节。只写看到的,不要猜测,不要寒暄。';

/// 调视觉模型把一张图转成文字。密钥轮换:一把被拒(401/403)、限流
/// (429)或上游出错(5xx)自动换下一把;全失败抛 [VisionDescribeException]。
Future<String> describeImage(
  VisionConfig config,
  Uint8List bytes,
  String mediaType, {
  http.Client? client,
  String prompt = visionPrompt,
}) async {
  if (!config.ready) throw const VisionDescribeException('图片理解还没配好');
  final own = client == null;
  final httpClient = client ?? http.Client();
  final base = config.baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
  final uri = Uri.parse('$base/chat/completions');
  final body = jsonEncode({
    'model': config.model.trim(),
    'messages': [
      {
        'role': 'user',
        'content': [
          {'type': 'text', 'text': prompt},
          {
            'type': 'image_url',
            'image_url': {'url': 'data:$mediaType;base64,${base64Encode(bytes)}'},
          },
        ],
      },
    ],
  });
  try {
    Object? lastError;
    for (final key in config.keys) {
      try {
        final response = await httpClient
            .post(uri, headers: {'content-type': 'application/json', 'authorization': 'Bearer $key'}, body: body)
            .timeout(const Duration(seconds: 90));
        if (response.statusCode == 200) {
          final decoded = jsonDecode(utf8.decode(response.bodyBytes));
          final text = _replyText(decoded);
          if (text != null && text.trim().isNotEmpty) return text.trim();
          lastError = '视觉模型没回文字';
          continue;
        }
        lastError = '视觉接口回 ${response.statusCode}';
        // 参数错(400)换密钥也没用,直接停。
        if (response.statusCode == 400) break;
      } catch (e) {
        lastError = e;
      }
    }
    throw VisionDescribeException('图片转描述失败:$lastError');
  } finally {
    if (own) httpClient.close();
  }
}

String? _replyText(Object? decoded) {
  if (decoded is! Map) return null;
  final choices = decoded['choices'];
  if (choices is! List || choices.isEmpty) return null;
  final message = (choices.first as Map?)?['message'];
  final content = (message as Map?)?['content'];
  if (content is String) return content;
  if (content is List) {
    return [
      for (final part in content)
        if (part is Map && part['text'] is String) part['text'] as String,
    ].join();
  }
  return null;
}

class VisionDescribeException implements Exception {
  const VisionDescribeException(this.message);
  final String message;
  @override
  String toString() => message;
}

class VisionConfigController extends Notifier<VisionConfig> {
  static const prefsKey = 'vision_describe_v1';
  bool _loaded = false;

  @override
  VisionConfig build() {
    unawaited(_load());
    return const VisionConfig();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted || _loaded) return;
      _loaded = true;
      final raw = prefs.getString(prefsKey);
      if (raw == null) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map) state = VisionConfig.fromJson(decoded.cast<String, Object?>());
    } catch (_) {
      // 存档读不了就当没配,不猜。
    }
  }

  Future<void> save(VisionConfig next) async {
    state = next;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(prefsKey, jsonEncode(next.toJson()));
  }
}

final visionConfigProvider = NotifierProvider<VisionConfigController, VisionConfig>(VisionConfigController.new);
