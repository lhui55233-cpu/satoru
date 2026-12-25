import 'package:dsh_app/state/memory_clear.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('字节数格式化', () {
    expect(formatMemoryBytes(0), '0 B');
    expect(formatMemoryBytes(512), '512 B');
    expect(formatMemoryBytes(2048), '2.0 KB');
    expect(formatMemoryBytes(48 * 1024 * 1024), '48.0 MB');
  });

  test('副标题只报可测的图片缓存', () {
    expect(memoryClearSubtitle(1024 * 1024), contains('图片缓存 1.0 MB'));
  });

  test('确认文案写清重启与中断,记录不动', () {
    expect(memoryClearConfirmBody, contains('重启引擎'));
    expect(memoryClearConfirmBody, contains('正在生成的回复会中断'));
    expect(memoryClearConfirmBody, contains('聊天记录、记忆、密钥和设置都不动'));
  });

  test('结果如实报释放量与重启成败', () {
    expect(
      memoryClearResult(freedImageCacheBytes: 2 * 1024 * 1024, engineRestarted: true),
      '已清图片缓存 2.0 MB,引擎已重启',
    );
    expect(
      memoryClearResult(freedImageCacheBytes: 0, engineRestarted: false),
      contains('引擎没停干净,没重启'),
    );
  });
}
