// 指纹隔离:默认环境保持真实;命名环境 persona 稳定且互不相同;
// 注入脚本带种子与噪声逻辑,不含原始未编码值。

import 'package:dsh_app/ui/web/browser_accounts.dart';
import 'package:dsh_app/ui/web/browser_fingerprint.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('default account keeps the real fingerprint', () {
    expect(BrowserFingerprint.forAccount(const BrowserAccount(id: 'x1', name: '')), isNull);
    expect(BrowserFingerprint.forAccount(const BrowserAccount(id: 'default', name: '默认')), isNull);
  });

  test('named account persona is stable across calls', () {
    const account = BrowserAccount(id: 'abc123', name: '小红书1');
    final a = BrowserFingerprint.forAccount(account)!;
    final b = BrowserFingerprint.forAccount(account)!;
    expect(a.userAgent, b.userAgent);
    expect(a.seed, b.seed);
    expect(a.userAgent, contains('Android'));
    expect(a.timezone, startsWith('Asia/'));
  });

  test('different environments get different personas', () {
    final seeds = <int>{};
    final agents = <String>{};
    for (var i = 0; i < 12; i++) {
      final fp = BrowserFingerprint.forAccount(BrowserAccount(id: 'env$i', name: '环境$i'))!;
      seeds.add(fp.seed);
      agents.add(fp.userAgent);
    }
    expect(seeds.length, 12);
    expect(agents.length, greaterThan(4));
  });

  test('script is idempotent-guarded and carries canvas/webgl noise', () {
    final fp = BrowserFingerprint.forAccount(const BrowserAccount(id: 'abc123', name: 'A'))!;
    expect(fp.script, contains('__satoruFp'));
    expect(fp.script, contains('getImageData'));
    expect(fp.script, contains('37446'));
    expect(fp.script, contains('${fp.seed}'));
  });
}
