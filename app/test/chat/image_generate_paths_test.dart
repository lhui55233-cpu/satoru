import 'package:dsh_app/ui/chat/widgets/tool_images.dart' show imageGeneratePaths;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('解析 image_generate 结果路径', () {
    expect(imageGeneratePaths('{"paths":["/ws/generated/image-1.png","/ws/generated/image-2.jpg"],"model":"img-1"}'), [
      '/ws/generated/image-1.png',
      '/ws/generated/image-2.jpg',
    ]);
  });

  test('读不懂返回空', () {
    expect(imageGeneratePaths('生成好了'), isEmpty);
    expect(imageGeneratePaths('{"paths":"nope"}'), isEmpty);
    expect(imageGeneratePaths(''), isEmpty);
  });
}
