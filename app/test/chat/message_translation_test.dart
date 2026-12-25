import 'package:dsh_app/state/message_translation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('translationTargetFor', () {
    test('中文译英文', () {
      expect(translationTargetFor('今天天气不错，我们去散步'), 'en');
    });
    test('英文译中文', () {
      expect(translationTargetFor('The weather is nice today, let us take a walk'), 'zh');
    });
    test('中文夹英文术语仍译英文', () {
      expect(translationTargetFor('这个 API 的 token 过期了，重新登录一下'), 'en');
    });
    test('英文夹中文词仍译中文', () {
      expect(translationTargetFor('She said the word for cat is 猫 in Chinese'), 'zh');
    });
    test('无可译文字返回 null', () {
      expect(translationTargetFor('12345 !!! ---'), isNull);
      expect(translationTargetFor(''), isNull);
    });
  });
}
