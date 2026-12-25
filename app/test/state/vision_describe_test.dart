import 'dart:convert';
import 'dart:typed_data';

import 'package:dsh_app/state/vision_describe.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final bytes = Uint8List.fromList([1, 2, 3]);

  VisionConfig config({bool enabled = true, List<String> keys = const ['k1']}) =>
      VisionConfig(enabled: enabled, baseUrl: 'https://vision.example/v1', model: 'vl-model', keys: keys);

  test('转描述:发 data URI 图片,回文字', () async {
    late http.Request seen;
    final client = MockClient((request) async {
      seen = request;
      return http.Response(
        jsonEncode({
          'choices': [
            {
              'message': {'content': '一只白猫戴墨镜'},
            },
          ],
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    final text = await describeImage(config(), bytes, 'image/png', client: client);
    expect(text, '一只白猫戴墨镜');
    expect(seen.url.toString(), 'https://vision.example/v1/chat/completions');
    expect(seen.headers['authorization'], 'Bearer k1');
    final body = jsonDecode(seen.body) as Map;
    expect(body['model'], 'vl-model');
    expect(seen.body, contains('data:image/png;base64,'));
  });

  test('密钥轮换:第一把限流换第二把', () async {
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      if (request.headers['authorization'] == 'Bearer bad') return http.Response('{}', 429);
      return http.Response(
        jsonEncode({
          'choices': [
            {
              'message': {'content': '好'},
            },
          ],
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    final text = await describeImage(config(keys: ['bad', 'good']), bytes, 'image/png', client: client);
    expect(text, '好');
    expect(calls, 2);
  });

  test('开关关或没配好不转', () async {
    expect(config(enabled: false).ready, isFalse);
    expect(const VisionConfig().ready, isFalse);
    expect(config().ready, isTrue);
    await expectLater(
      describeImage(
        config(enabled: false),
        bytes,
        'image/png',
        client: MockClient((_) async => http.Response('', 200)),
      ),
      throwsA(isA<VisionDescribeException>()),
    );
  });

  test('配置存取往返', () {
    final restored = VisionConfig.fromJson(config(keys: ['a', 'b']).toJson());
    expect(restored.enabled, isTrue);
    expect(restored.baseUrl, 'https://vision.example/v1');
    expect(restored.keys, ['a', 'b']);
  });
}
